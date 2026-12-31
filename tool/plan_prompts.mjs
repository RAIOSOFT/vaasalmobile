// Copies the Plan AI prompts and option lists from the web app by running the web app's own code.
//   node tool/plan_prompts.mjs ../gbot
// Writes assets/prompts/plan_ai.json (templates with {{slots}}) and test/fixtures/plan_prompts.json
// (finished prompts from the web, which the tests compare with what the app builds).
import { createHash } from 'node:crypto';
import { readFileSync, writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const web = resolve(process.argv[2] ?? '../gbot');
const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const ts = createRequire(`${web}/package.json`)('typescript');

/** A class holding only the named members of the web class, without Angular. */
function extract(file, methods, fields = []) {
  const source = ts.createSourceFile(file, readFileSync(`${web}/src/app/${file}`, 'utf8'), ts.ScriptTarget.Latest, true);
  const cls = source.statements.find(ts.isClassDeclaration);
  const parts = [...methods, ...fields].map(name => {
    const member = cls.members.find(m => m.name?.getText() === name && (m.body || m.initializer));
    if (!member) throw new Error(`${file}: ${name} not found`);
    return member.body ? member.getText() : `${name} = ${member.initializer.getText()};`;
  });
  const js = ts.transpileModule(`class Extracted {\n${parts.join('\n')}\n}`, { compilerOptions: { target: 'ES2022' } }).outputText;
  return new Function(`${js}; return Extracted;`)();
}

const PlanAi = extract('features/plan-ai/feature-shell/plan-ai.component.ts',
  ['getVastuCompliancePrompt', 'getBaseAlternativePromptText', 'generateDescriptionPrompt', 'generatePromptText',
    'getTechnicalRequirements', 'capitalizeFirst', 'handleApplyChanges', 'getCleanImageUrl']);
const Preview = extract('features/plan-ai/ui/plan-preview/plan-preview.component.ts', ['getStrictPreservationRules']);
const Rooms = extract('core/services/vimana.service.ts', ['buildVimanaPrompt']);
const Options = extract('features/plan-ai/ui/vimana/vimana.component.ts', [],
  ['roomTypes', 'styles', 'colorPalettes', 'lightingOptions', 'sampleRooms', 'modifySuggestions']);

function planAi({ floors = 1, area = 1500, bhk = '3', facing = 'NORTH', vastu = true }) {
  const it = new PlanAi();
  return Object.assign(it, {
    floors: () => floors, totalArea: () => area, configuration: () => bhk, facingDirection: () => facing, isVastuEnabled: () => vastu,
  });
}

/** The prompt handleApplyChanges() would send, caught instead of sent. */
async function modifyPrompt(it, event, image) {
  const signal = v => Object.assign(() => v, { set() {} });
  let sent;
  Object.assign(it, {
    selectedPlan: signal({ id: 'p', imagearray: [image] }), isGenerating: signal(false), userCredits: signal(999), activeModifyCost: () => 30,
    showPreviewModal: signal(false), scrollToTop() {}, plans: signal([]), errorMsg: signal(null), authService: { user: () => null },
    imageUploadService: { uploadFromBase64: async () => 'https://img.test/marked.jpg' },
    planAiService: { getCachedPlan: async () => ({ hit: false }), generateAlternativeFloorPlan: prompt => (sent = prompt, { subscribe() {} }) },
  });
  await it.handleApplyChanges(event);
  return sent;
}

const swap = (text, pairs) => pairs.reduce((t, [from, to]) => {
  if (!t.includes(from)) throw new Error(`Expected to find "${from.slice(0, 60)}"`);
  return t.replaceAll(from, to);
}, text);

// ── Floor plans ─────────────────────────────────────────────────────────────
const templates = {};
for (const floors of [1, 2, 3]) for (const variation of [false, true]) for (const vastu of [true, false]) {
  const it = planAi({ floors, area: 7777, bhk: '8888', facing: 'ZZZ', vastu });
  it.getVastuCompliancePrompt = () => '{{vastu}}';
  it.generatePromptText = () => '{{request}}';
  templates[`plan-${floors}-${variation ? 'variation' : 'new'}-${vastu ? 'vastu' : 'free'}`] =
    swap(it.getBaseAlternativePromptText(floors, variation), [['7777', '{{area}}'], ['723', '{{sqm}}'], ['Zzz', '{{facing}}'], ['8888', '{{bedrooms}}']]);
}
const facings = ['NORTH', 'SOUTH', 'EAST', 'WEST', 'NORTH-EAST', 'NORTH-WEST', 'SOUTH-EAST', 'SOUTH-WEST'];
for (const f of facings) {
  templates[`vastu-new-${f}`] = planAi({ facing: f }).getVastuCompliancePrompt(f, '', true);
  templates[`vastu-change-${f}`] = planAi({ facing: f }).getVastuCompliancePrompt(f, '');
}
templates['free-new'] = planAi({ vastu: false }).getVastuCompliancePrompt('NORTH', '', true);
templates['free-change'] = planAi({ vastu: false }).getVastuCompliancePrompt('NORTH', '');
for (const vastu of [true, false]) for (const compare of [true, false]) {
  templates[`describe-${compare ? 'compare' : 'single'}-${vastu ? 'vastu' : 'free'}`] =
    planAi({ vastu }).generateDescriptionPrompt('{{request}}', compare);
}
{
  const it = planAi({});
  it.getVastuCompliancePrompt = () => '{{vastu}}';
  templates.change = swap(await modifyPrompt(it, { suggestion: 'SUGGESTION', pins: [], generalSuggestion: '' }, 'https://img.test/IMAGE'), [
    ['User request: "SUGGESTION"\n\nINSTRUCTION: Modify the floor plan to implement this change.', '{{instructions}}'],
    ['https://img.test/IMAGE', '{{image}}'],
  ]);
  templates['change-rules'] = new Preview().getStrictPreservationRules();
}

// ── Rooms ───────────────────────────────────────────────────────────────────
const options = new Options();
const rooms = new Rooms();
const room = (style, type, extra = {}) => rooms.buildVimanaPrompt(style, type, 7777, 8888, { colorPalette: 'PALETTE', lighting: 'LIGHT', ...extra });
const STYLE = 'DESIGN STYLE GUIDELINES', TAIL = '\n\nARCHITECTURAL TRANSFORMATION DIRECTIVES:', HEAD = 'INR 8888\n\n';
const sections = text => {
  const [head, style, tail] = [text.indexOf(HEAD) + HEAD.length, text.indexOf(STYLE), text.lastIndexOf(TAIL)];
  if (head < HEAD.length || style < head || tail < style) throw new Error('The room prompt changed shape');
  return { head: text.slice(0, head), room: text.slice(head, style).trimEnd(), style: text.slice(style, tail), tail: text.slice(tail) };
};
const roomText = {}, styleText = {};
for (const { name } of options.roomTypes) roomText[name] = sections(room('Japandi', name)).room;
for (const { name } of options.styles) styleText[name] = sections(room(name, 'Kitchen')).style;
const names = text => swap(text, [['STYLE_X', '{{style}}'], ['ROOM_X', '{{room}}']]);
for (const [key, extra] of Object.entries({ 'room-plain': {}, 'room-request': { prompt: 'R3QU3ST' }, 'room-change': { prompt: 'R3QU3ST', isModification: true } })) {
  let { head, tail } = sections(room('STYLE_X', 'ROOM_X', extra));
  if (extra.prompt) head = swap(head, [['R3QU3ST', '{{request}}']]);
  head = swap(names(head), [['7777', '{{area}}'], ['8888', '{{budget}}'], ['PALETTE', '{{palette}}'], ['LIGHT\n', '{{lighting}}\n']]);
  templates[key] = `${head}{{roomText}}\n\n{{styleText}}${swap(names(tail), [['(PALETTE)', '({{palette}})'], ['(LIGHT)', '({{lighting}})']])}`;
}

// The upper-case room name is written by the web as ROOM_X too, so mark where it has to be upper case.
for (const key of ['room-plain', 'room-request', 'room-change']) templates[key] = templates[key].replace('into a dedicated {{room}}', 'into a dedicated {{ROOM}}');

writeFileSync(`${root}/assets/prompts/plan_ai.json`, JSON.stringify({
  templates, rooms: roomText, styles: styleText,
  options: {
    styles: options.styles.map(s => ({ name: s.name, image: s.sampleImg })),
    palettes: options.colorPalettes.map(p => ({ name: p.name, colors: p.colors })),
    lighting: options.lightingOptions.map(l => l.name),
    samples: options.sampleRooms.map(s => ({ title: s.title, room: s.roomType, image: s.imageUrl })),
    ideas: options.modifySuggestions.map(s => s.replace(/^[^\p{L}]+/u, '')),
  },
}, null, 1));

// ── What the web really sends, for the tests ────────────────────────────────
const cases = [];
const add = (kind, input, text) => cases.push({ kind, input, length: text.length, sha256: createHash('sha256').update(text).digest('hex') });
const specs = [
  { floors: 1, area: 1500, bhk: '3', facing: 'NORTH', vastu: true }, { floors: 2, area: 2450, bhk: '4+', facing: 'NORTH-EAST', vastu: true },
  { floors: 3, area: 3200, bhk: '2', facing: 'SOUTH', vastu: false }, { floors: 1, area: 899, bhk: '1', facing: 'WEST', vastu: true },
];
for (const spec of specs) {
  for (const variation of [false, true]) add('plan', { ...spec, variation }, planAi(spec).getBaseAlternativePromptText(spec.floors, variation));
  add('describe', { ...spec, compare: false }, planAi(spec).generateDescriptionPrompt(planAi(spec).generatePromptText(), false));
  const rules = new Preview().getStrictPreservationRules();
  const text = 'Make the kitchen bigger and east facing';
  add('change', { ...spec, text, image: 'https://img.test/a.png?alt=media' },
    await modifyPrompt(planAi(spec), { suggestion: `General Request: ${text}\n\n${rules}`.trim(), pins: [], generalSuggestion: text }, 'https://img.test/a.png?alt=media'));
  const pins = [{ coordinates: { x: 12.345, y: 60 }, comment: 'Add a window' }, { coordinates: { x: 99.96, y: 0 }, comment: '' }];
  add('change', { ...spec, text: '', pins: pins.map(p => ({ x: p.coordinates.x, y: p.coordinates.y, note: p.comment })), image: 'https://img.test/a.png?alt=media' },
    await modifyPrompt(planAi(spec), { suggestion: 'x', markedImage: 'data', pins, generalSuggestion: '' }, 'https://img.test/a.png?alt=media'));
}
for (const { name: type } of options.roomTypes) for (const { name: style } of options.styles) {
  for (const [request, change] of [['', false], ['Teak floor and a reading nook', false], ['Brighter curtains', true]]) {
    const input = { room: type, style, area: 180, budget: 500000, palette: 'Navy & Gold', lighting: 'Golden Hour', request, change };
    add('room', input, rooms.buildVimanaPrompt(style, type, 180, 500000, { colorPalette: input.palette, lighting: input.lighting, prompt: request, isModification: change }));
  }
}
writeFileSync(`${root}/test/fixtures/plan_prompts.json`, JSON.stringify(cases));
console.log(`${Object.keys(templates).length} templates, ${cases.length} prompts to compare`);
