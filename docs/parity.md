# Web and mobile parity

## On mobile

| Area | Included | Still only on the web |
| --- | --- | --- |
| Home | Posts from Vaasal, consultants, shops and shared plans in one feed, likes, comments and replies, jobs as stories, bills and rent due, sponsored products | Coupons and offers strip (it leads to buying tokens) |
| Account | Email and phone sign-in, Google (needs setup), username, terms, profile, photo | Apple sign-in (required by Apple if Google is offered), account deletion (required by both stores; the web has none) |
| Properties | Add, edit, archive, delete, units, tenant, accept a shared property | Inviting people and changing their access, editing amenities, floor plans |
| Bills | All, including repeating bills and attachments | |
| Rent | Requests, payment, confirmation, repeating rent, history | Rental agreement generator |
| Jobs | Thread, materials, payments, income, expenses as bills, photos, files | Recording video |
| Documents | Encrypted upload and opening, warranties and AMC dates | Editing a saved document, buying storage |
| Memories | Photo albums | Video |
| Plan AI: floor plans | New plan, another layout, changes by text or by marking rooms, details, share or save the picture, history | Plans attached to a property |
| Plan AI: room designs (Vimana) | From a photo or a sample, before and after, restyle, share or save the picture, history | |
| Saved plans | Save, search, open, versions, sharing by username, invites, people, leaving, changes with AI paid from group tokens | Invite links, giving tokens to one member (refused by the rules, see below), changing a room design with a group |
| Plan chat | Messages, editing your own, photos, comments pinned to a place, new drawings, saving a drawing as a version | |
| Tokens | Balance, daily gift, purchases, what tokens were used for | Buying tokens, referrals |
| Consultants | Search by name, skill or place, filters, profiles, projects, posts with likes, comments and replies, following | Joining as a consultant and the consultant's workspace |
| Marketplace for buyers | Products by category, search or shops at your pincode, sponsored products, product and shop pages, shop posts, questions to shops from both sides, calling a shop | Quotations, product reviews, shops found by distance |
| Reviews | Built, but hidden: the web's security rules refuse them (see below) | |
| Chats | Consultant and shop enquiries from both sides, plan chats, unread count, confirm or decline, sharing a saved plan with a consultant | Project chats |
| Notifications | Property and plan invites, rent to pay, rent to confirm. New messages show on the Chats tab | Push notifications |

## Not on mobile yet, in suggested order

1. Consultant workspace: joining, enquiries, projects, documents and gallery.
2. Shop owner tools: products, posts, quotations and orders. Quotations for buyers come with it.
3. Events.

Push notifications can come at any point once the apps are registered in Firebase. They matter more now that there are chats.
The marketplace's staff, attendance, payroll and sales reports are planned to stay on the web.

The admin console stays on the web.

## Where Plan AI differs from the web on purpose

- Tokens are taken only after a picture comes back. The web takes them first for room designs, and when the service fails it shows the person's own photo as the finished design.
- The general request is sent together with the marks. The web drops it when there are marks.
- The web's shared plan cache is not used. Its lookup never matches what it saves.

The app sends the same prompts as the web, checked against 416 real ones in `test/plan_ai_test.dart`.

## Keeping it smooth

- Pictures saved as text are unpacked once, in the background, and then come from memory (`lib/core/picture.dart`).
- A screen's data stays for two minutes after it closes (`ref.warm()` in `lib/core/providers.dart`), so going back shows it at once without reading it again.
- Products and shops open with what the last page already had, while the latest is read.
- `integration_test/smoothness_test.dart` walks the busiest screens and prints frame times. Compare runs on the same device.

## Where the home feed and marketplace differ from the web on purpose

- The feed is read a few posts at a time from every kind and mixed by date. Vaasal's pinned posts stay on top.
- Products are read a page at a time, because their photos are saved inside them. The web downloads all of them.
- Only the person's own shop enquiries are read.
- Ratings show only once there are reviews. The web gives every new product 5 stars.
- A product whose shop can't be found has no shop or phone number. The web shows an invented shop with one.
- Shop posts take likes but no comments, as on the web.

**One index makes the feed cheaper.** `firestore.indexes.json` has no collection-group index for `posts` by `timestamp`, newest first. Without it the app asks up to 24 consultants one by one for their two latest posts. With it, the app reads only the newest few, and nobody's posts are left out. The app switches by itself once the index exists.

## Where consultants and chats differ from the web on purpose

- Only the person's own enquiries are read.
- Two people sending at once both keep their message. The web saves the whole list, so one can be lost.
- A follow does not save the follower's email and phone.
- Missing details are left out. The web fills in a price, a 5.0 rating, skills and a next free date.
- Place search knows other names (Cochin, Kochi, Ernakulam) but not every small town. The web looks those up with outside services.

**Reviews need a security rule.** `firestore.rules` has no entry for `vaasal-consultant/{id}/reviews`, so reading and writing are refused, on the web too. Reviews appear in the app by themselves once it is added. The app saves one per person, under their own id. The average on the profile also has to be worked out by a Cloud Function, because customers may not change a consultant's rating.

## Where shared plans differ from the web on purpose

- A group has one token balance that everyone on the plan can use. The web can also give tokens to one member, but it takes them out of the group first and the rules then refuse the second half, so they are lost.
- Who has access and the token balance are read from the owner's copy. Each member's own copy goes out of date.
- Every message has its own id. The web numbers them, so two people sending at once can overwrite each other.
- Pins are stored in the web's frame, so they show in the same spot on the main plan in both apps. The web's small chat preview crops the picture, so its own pins can look slightly off there.
- Only the owner is offered "Save as a new version", because the rules refuse it from anyone else.
- Changes with AI also stay in the history of the person who made them.
- Someone who signed up by phone and has no email can't be invited, as on the web.

## Decisions needed

- **Selling tokens in the app.** The web uses Razorpay. Apple and Google generally require their own billing for digital goods such as AI tokens, and take a commission. Options: in-app purchase, or sell only on the web.
