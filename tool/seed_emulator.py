#!/usr/bin/env python3
"""Fills the local emulators with a demo landlord, tenant and consultants. Needs tool/emulators.sh running.

    python3 tool/seed_emulator.py

Sign in on the app (env/emulator.json) as owner@example.test or tenant@example.test,
password local-test-only. These accounts exist only in the emulator.
"""
import base64
import json
import pathlib
import subprocess
import tempfile
import time
import urllib.request
from datetime import date, timedelta

PROJECT, PASSWORD = "demo-vaasal", "local-test-only"
NOW, TODAY = int(time.time() * 1000), date.today()


def call(url, body, method="POST"):
    request = urllib.request.Request(url, json.dumps(body).encode(), method=method,
                                     headers={"Content-Type": "application/json", "Authorization": "Bearer owner"})
    with urllib.request.urlopen(request) as response:
        return json.load(response)


def value(v):
    if v is None: return {"nullValue": None}
    if isinstance(v, bool): return {"booleanValue": v}
    if isinstance(v, int): return {"integerValue": str(v)}
    if isinstance(v, dict): return {"mapValue": {"fields": {k: value(x) for k, x in v.items()}}}
    if isinstance(v, list): return {"arrayValue": {"values": [value(x) for x in v]}}
    return {"stringValue": v}


def put(path, data):
    call(f"http://localhost:8080/v1/projects/{PROJECT}/databases/(default)/documents/{path}",
         {"fields": {k: value(v) for k, v in data.items()}}, "PATCH")


def account(name, handle):
    base = "http://localhost:9099/identitytoolkit.googleapis.com/v1/accounts"
    body = {"email": f"{handle}@example.test", "password": PASSWORD, "returnSecureToken": True}
    try:
        uid = call(f"{base}:signUp?key=demo", body)["localId"]
    except urllib.error.HTTPError:
        uid = call(f"{base}:signInWithPassword?key=demo", body)["localId"]
    put(f"vaasal-users/{uid}", {"uid": uid, "email": body["email"], "displayName": name, "username": handle, "role": "user",
        "phoneNumber": "", "phoneVerified": False, "photoURL": "", "availablecredits": 150, "tokensPurchased": 150,
        "tokensConsumed": 0, "agreementAccepted": True, "welcomeBonusApplied": True})
    # What others may see and search by. The app keeps these up to date for real accounts.
    put(f"vaasal-usernames/{handle}", {"uid": uid, "email": body["email"]})
    put(f"vaasal-people/{uid}", {"name": name, "photoURL": "", "username": handle})
    put(f"vaasal-emails/{body['email']}", {"uid": uid})
    return uid


def day(offset): return (TODAY + timedelta(days=offset)).isoformat()


owner, tenant = account("Meera Nair", "owner"), account("Ravi Kumar", "tenant")
put("vaasal-admin-config/daily-gift", {"isEnabled": True, "dailyTokens": 5})
put("vaasal-admin-config/welcome-bonus", {"bonusTokens": 150})

lease = {"name": "Ravi Kumar", "phone": "9876543210", "rentAmount": 18000, "userId": tenant, "username": "tenant",
         "leaseStartDate": day(-200), "leaseEndDate": day(165)}
common = {"userId": owner, "ownerName": "Meera Nair", "ownerUsername": "owner", "isDeleted": False}
put("vaasal-properties/lake", {**common, "title": "Lake View House", "propertyType": "House", "status": "Rented Out",
    "address": "12 Lake Road", "city": "Kochi", "state": "Kerala", "pincode": "682001", "sizeArea": "1450 sq.ft",
    "electricityConsumerNumber": "1155678901234", "tenant": lease, "createdAt": NOW - 9000})
put("vaasal-properties/palm", {**common, "title": "Palm Residency", "propertyType": "Apartment", "status": "Self Occupied",
    "address": "MG Road", "city": "Thrissur", "createdAt": NOW - 8000})
for i, (label, status) in enumerate([("Flat 1A", "Available"), ("Flat 1B", "Self Occupied")]):
    put(f"vaasal-properties/palm/units/u{i}", {"houseNumber": label, "status": status, "userId": owner,
        "parentPropertyId": "palm", "isDeleted": False, "createdAt": NOW + i})

for i, (title, category, amount, due, status) in enumerate([
        ("KSEB electricity", "Electricity", 2450, 2, "Pending"), ("Water authority", "Water", 640, -3, "Pending"),
        ("Property tax", "Property Tax", 7800, 24, "Pending"), ("Fibre internet", "Internet", 999, -20, "Paid")]):
    put(f"vaasal-bills/bill{i}", {"userId": owner, "propertyId": "lake", "propertyTitle": "Lake View House", "title": title,
        "category": category, "amount": amount, "dueDate": day(due), "status": status, "createdAt": NOW,
        **({"paidDate": day(due)} if status == "Paid" else {})})

put("vaasal-jobs/job0", {"userId": owner, "propertyId": "lake", "propertyTitle": "Lake View House", "title": "Bathroom repair",
    "kind": "job", "status": "In Progress", "createdAt": NOW - 7_200_000, "lastEntryAt": NOW - 3_600_000,
    "lastEntryPreview": "💰 ₹3,500 payment", "totalMaterialCost": 8200, "totalPaymentAmount": 3500})
author = {"uid": owner, "name": "Meera Nair"}
for i, entry in enumerate([
        {"type": "text", "text": "Mason is coming on Saturday morning."},
        {"type": "material", "material": {"name": "Wall tiles", "quantity": "12 boxes", "cost": 8200, "date": day(-1)}},
        {"type": "payment", "payment": {"amount": 3500, "paidTo": "Suresh", "method": "UPI", "date": day(0)}}]):
    put(f"vaasal-jobs/job0/entries/e{i}", {**entry, "createdBy": author, "createdAt": NOW - 7_000_000 + i * 1_000_000})

for i, (status, due) in enumerate([("requested", 3), ("paid", -27), ("received", -58)]):
    put(f"vaasal-rent-requests/rent{i}", {"requesterUid": owner, "requesterName": "Meera Nair", "requesterUsername": "owner",
        "payerUid": tenant, "payerName": "Ravi Kumar", "payerUsername": "tenant", "propertyId": "lake",
        "propertyTitle": "Lake View House", "unitId": None, "title": "Rent — " + (TODAY + timedelta(days=due)).strftime("%B %Y"),
        "amount": 18000, "dueDate": day(due), "status": status, "createdAt": NOW - i * 1000, "updatedAt": NOW - i * 1000,
        **({"paymentMode": "UPI", "paidDate": day(due)} if status != "requested" else {})})

put(f"vaasal-users/{owner}/vaasaldocuments/w0", {"userId": owner, "title": "Water heater", "name": "Water heater",
    "documenttype": "warranty", "brand": "Racold", "modelNumber": "Eterno 25", "expiryDate": day(20), "propertyid": "lake",
    "encrypted": False, "isDeleted": False, "uploadedAt": NOW, "createdAt": NOW, "files": []})


def picture(name, width):
    """One of the web app's own pictures, small enough to sit inside a document. Empty without the web repo."""
    source = pathlib.Path(__file__).resolve().parents[2] / "gbot" / name
    if not source.exists(): return ""
    with tempfile.TemporaryDirectory() as folder:
        out = pathlib.Path(folder) / "p.jpg"
        subprocess.run(["sips", "-s", "format", "jpeg", "-Z", str(width), str(source), "--out", str(out)], check=True, capture_output=True)
        return "data:image/jpeg;base64," + base64.b64encode(out.read_bytes()).decode()


facade, tiles, kitchen = picture("src/assets/blueprint_facade.jpg", 700), picture("public/images/tiles_cat.png", 500), picture("public/images/kitchen_banner.png", 700)
for key, data in {
        "menon": {"name": "Anil Menon", "firmName": "Menon Architects", "consultantType": "Architect", "category": "Design Architects",
            "status": "Approved", "createdBy": tenant, "experienceYears": "10+", "availableNow": True, "location": "Kochi, Kerala",
            "bio": "Homes designed for the Kerala monsoon: deep verandas, good drainage and rooms that stay cool.", "coverImageUrl": facade,
            "skills": ["Tropical homes", "Renovation", "3D views"], "languagesSpoken": ["Malayalam", "English"],
            "serviceLocations": [{"city": "Thrissur", "state": "Kerala"}, {"city": "Kochi", "state": "Kerala", "pincode": "682001"}]},
        "das": {"name": "Bina Das", "consultantType": "Structural Engineer", "category": "Structural Engineers", "status": "Pending",
            "createdBy": "demo-das", "experienceYears": "5+", "location": "Chennai, Tamil Nadu", "skills": ["Foundations", "Retrofitting"]},
        "rao": {"name": "Kiran Rao", "firmName": "Rao Interiors", "consultantType": "Interior Designer", "category": "Interior & Landscape",
            "status": "Approved", "createdBy": "demo-rao", "experienceYears": "1", "location": "Bengaluru, Karnataka", "skills": ["Kitchens"]}}.items():
    put(f"vaasal-consultant/{key}", {"rating": 5, "reviewCount": 0, "followersCount": 0, **data})
put("vaasal-consultant/menon/projects/court", {"name": "Courtyard House", "category": "Residential", "role": "Lead architect", "status": "Completed",
    "completionYear": "2025", "city": "Kochi", "state": "Kerala", "description": "A four-bedroom home around an open courtyard.", "visibility": "Public",
    "coverImage": facade, "galleryImages": [facade, kitchen, tiles], "timestamp": NOW - 90_000_000, "beforeAfterImages": [{"before": tiles, "after": kitchen}],
    "metrics": {"area": "2,400 sq.ft", "budget": "₹85 lakh", "duration": "14 months"}})
put("vaasal-consultant/menon/posts/tiles", {"consultantId": "menon", "caption": "Floor tiles go down this week at the Courtyard House.",
    "images": [tiles, kitchen], "taggedProjectId": "court", "taggedProjectName": "Courtyard House", "timestamp": NOW - 5_400_000, "likes": 0,
    "likedByUids": [], "comments": []})
put("vaasal-consultant-enquiries/ENQ-demo", {"id": "ENQ-demo", "consultantId": "rao", "consultantName": "Kiran Rao", "consultantRole": "",
    "consultantCreatedBy": "demo-rao", "customerUid": owner, "customerName": "Meera Nair", "projectName": "General Enquiry", "status": "Pending",
    "timestamp": NOW - 600_000, "lastMessage": "Yes, I can visit on Friday.", "unreadForUids": [owner], "messages": [
        {"id": f"msg-{NOW - 90_000_000}-1", "sender": "buyer", "senderName": "Meera Nair", "text": "Do you redo small kitchens?", "timestamp": "10:00 AM"},
        {"id": f"msg-{NOW - 600_000}-2", "sender": "seller", "senderName": "Kiran Rao", "text": "Yes, I can visit on Friday.", "timestamp": "11:00 AM"}]})


def shared_plan(key, title, mine, other, joined, tokens=0):
    """One person's saved plan with another person invited, stored the way the web does: a copy in each folder."""
    (uid, name, handle), (_, _, guest) = mine, other
    email = f"{guest}@example.test"
    data = {"id": key, "title": title, "category": "Floor Plan", "planType": "generation", "version": 1, "subversion": False, "customPlanId": key,
            "desc": json.dumps({"floorType": "Ground floor", "builtupArea": "1800 sqft", "directionFacing": "East", "bedrooms": 3}),
            "imagearray": [plan_picture], "originalImageUrl": plan_picture, "cdate": NOW - 4_000_000, "ownerUid": uid, "ownerEmail": f"{handle}@example.test",
            "collaborators": [email], "acceptedCollaborators": [email] if joined else [], "collaboratorRoles": {email: "Editor"}, "groupTokenPool": tokens}
    put(f"vaasal-savedplans/{uid}/savedplans/{key}", data)
    put(f"vaasal-savedplans/{email}/savedplans/{key}", data)
    put(f"vaasal-collaborators/{key}", {"ownerUid": uid, "rootPlanId": key})
    for who, display, h in [mine] + ([other] if joined else []):
        put(f"vaasal-collaborators/{key}/members/{who}", {"uid": who, "name": display, "email": f"{h}@example.test", "photoURL": "",
            "role": "Owner" if who == uid else "Editor", "planId": key, "ownerUid": uid})


plan_picture = picture("src/assets/blueprint_plan.jpg", 1000)
meera, ravi = (owner, "Meera Nair", "owner"), (tenant, "Ravi Kumar", "tenant")
shared_plan("plan_lake", "Lake Road house", meera, ravi, joined=True, tokens=60)
shared_plan("plan_shop", "Shop with a flat above", ravi, meera, joined=False)
for i, (uid, name, text, extra) in enumerate([
        (owner, "Meera Nair", "What do you think of this layout?", {}),
        (tenant, "Ravi Kumar", "Could this wall move out a little?", {"pinX": 190, "pinY": 70})]):
    sent = time.strftime("%Y-%m-%dT%H:%M:%S.000Z", time.gmtime(NOW / 1000 - 3000 + i * 900))
    put(f"vaasal-collaborators/plan_lake/messages/message{i + 1}", {"planId": "plan_lake", "senderUid": uid, "senderName": name, "content": text,
        "senderEmail": "", "senderPhotoURL": "", "timestamp": sent, "readBy": [uid], **extra})


def iso(ms): return time.strftime("%Y-%m-%dT%H:%M:%S.000Z", time.gmtime(ms / 1000))


door, bath = picture("public/images/doors_cat.png", 500), picture("public/images/bathroom_cat.png", 500)
for key, label, icon in [("tiles", "Tiles", "🧱"), ("doors", "Doors", "🚪"), ("electrical", "Electrical", "💡"), ("paint", "Paint", "🎨")]:
    put(f"vaasal-categories/{key}", {"id": key, "label": label, "icon": icon, "active": True})
put("vaasal-mpusers/demo-tiles", {"name": "Kochi Tile House", "logo": "🧱", "banner": kitchen, "category": "Tiles", "location": "Kochi", "pincode": "682001",
    "address": "NH Bypass, Edappally", "contact": "9876500000", "description": "Floor and wall tiles for homes, with delivery across Ernakulam.",
    "operatingHours": "9 am to 7 pm", "yearsInBusiness": 12, "verified": True, "rating": 5, "reviewCount": 0})
put("vaasal-mpusers/demo-wood", {"name": "Malabar Woodworks", "logo": "", "banner": "linear-gradient(red, blue)", "category": "Doors",
    "location": "Kozhikode", "pincode": "682001", "description": "Teak doors and windows made to order.", "verified": False})
put(f"vaasal-users/{owner}", {"uid": owner, "email": "owner@example.test", "displayName": "Meera Nair", "username": "owner", "role": "user",
    "phoneNumber": "", "phoneVerified": False, "photoURL": "", "availablecredits": 150, "tokensPurchased": 150, "tokensConsumed": 0,
    "agreementAccepted": True, "welcomeBonusApplied": True, "address": "12 Lake Road", "pincode": "682001"})
for i, (name, shop, category, price, was, image, extra) in enumerate([
        ("Matte grey floor tile", "demo-tiles", "tiles", 62, 80, tiles, {"isPromoted": True, "description": "600 x 600 mm, anti-skid. Price per sq.ft."}),
        ("Handmade blue wall tile", "demo-tiles", "tiles", 145, 0, bath, {"badge": "New"}),
        ("Teak front door", "demo-wood", "doors", 48500, 56000, door, {"isPromoted": True}),
        ("Tile adhesive, 20 kg", "demo-tiles", "tiles", 420, 0, "🪣", {}),
        ("Carved door, made to order", "demo-wood", "doors", 0, 0, "🚪", {"inStock": False})]):
    put(f"vaasal-mpproducts/demo{i}", {"name": name, "supplier": {"demo-tiles": "Kochi Tile House", "demo-wood": "Malabar Woodworks"}[shop],
        "businessid": shop, "category": category, "price": price, "originalPrice": was, "image": image, "inStock": True, "rating": 5, "reviewCount": 0, **extra})
put("vaasal-mpposts/offer", {"businessId": "demo-tiles", "shopName": "Kochi Tile House", "shopLogo": "🧱", "title": "Monsoon offer",
    "content": "Anti-skid floor tiles at a lower price until Sunday.", "postType": "offer", "discountText": "23% off", "mediaUrl": tiles,
    "productId": "demo0", "productName": "Matte grey floor tile", "productPrice": 62, "productOriginalPrice": 80, "productImage": tiles,
    "status": "published", "createdAt": iso(NOW - 9_000_000), "likesCount": 0, "likedByUids": []})
put("vaasal-posts/welcome", {"content": "Five checks before the monsoon: clear the gutters, test the sump pump, seal window frames, trim branches near the roof and photograph every room for your records.",
    "imageUrl": facade, "status": "Published", "isPinned": True, "createdAt": NOW - 200_000_000})
put("vaasal-posts/kitchen", {"content": "Planning a small kitchen? Keep the sink, hob and fridge within a few steps of each other.", "imageUrl": kitchen,
    "status": "Published", "createdAt": NOW - 12_000_000})
put("vaasal-posts-comments/c1", {"postId": "kitchen", "userId": tenant, "userName": "Ravi Kumar", "username": "tenant", "userPhotoURL": "",
    "text": "We did this in our flat and it helped.", "createdAt": NOW - 9_000_000, "replies": []})
put(f"vaasal-posts-likes/kitchen_{tenant}", {"postId": "kitchen", "userId": tenant, "likedAt": NOW - 9_000_000})


def upload(name, picture_data):
    """Puts a picture in the storage emulator, the way the web keeps property photos. Returns its address."""
    if not picture_data: return ""
    base = "http://localhost:9199/v0/b/demo-vaasal.appspot.com/o"
    request = urllib.request.Request(f"{base}?name={name}", base64.b64decode(picture_data.split(",")[1]), method="POST",
                                     headers={"Content-Type": "image/jpeg", "Authorization": "Bearer owner"})
    with urllib.request.urlopen(request) as response:
        stored = json.load(response)
    return f"{base}/{name}?alt=media&token={stored['downloadTokens'].split(',')[0]}"


call(f"http://localhost:8080/v1/projects/{PROJECT}/databases/(default)/documents/vaasal-properties/lake?updateMask.fieldPaths=profileImageUrl",
     {"fields": {"profileImageUrl": value(upload("lake.jpg", picture("public/images/building_materials_cat.png", 1000)))}}, "PATCH")
print("Seeded. Sign in as owner@example.test")
