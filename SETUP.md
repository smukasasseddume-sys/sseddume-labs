# Sseddume Labs: setup guide (build 1.5)

## What is new in 1.5
- **Services.** When you add a product, switch on **This is a service (no stock)** for things you do or rent out: a haircut, a room night, laundry, delivery. A service is sold like any product but nothing is counted in stock, and you can enter what it costs you per unit so profit by product still works. Services cannot be stocked or counted.
- **More unit types.** Besides g, ml and pc, the smallest unit can now be a bottle, tin, packet, sachet, tray, roll, bag, bunch, box, plate, cup, glass, tot, portion, or a service unit (night, hour, day, session, trip). Tap **More units** and, if yours is not there, type any word (debe, heap...). Crates, cartons and sacks stay as your own bigger units: for example, base unit bottle and a unit "crate = 24". Quantities now read "12 bottles".
- **Discount window.** On Sell, with items in the cart, tap the % button next to Charge: give an amount or a percentage, add a reason (staff, regular customer, bulk, complimentary, damaged), see the new total, then charge. The receipt shows subtotal and discount, and Reports shows "Discounts given". Profit by product stays correct because the discount is shared over the items. Only owners and managers can give discounts; the owner can switch it on for other workers in Team > permissions (**Give discounts**). The database upgrades itself (no SQL).
- **Back-up reminder.** An owner whose shop is only on one phone now sees a banner to connect it to the cloud.
- Small safety fixes: a few screens no longer risk an error if you leave them while a list is loading.

## What is new in 1.4: iPhone / iPad (iOS)
Same app, same licences, same cloud. Build it with GitHub > Actions > **Build iOS** > Run workflow (it runs on a Mac machine at GitHub; you do not need a Mac).
- **Part 1, no Apple account needed:** every run builds the app without signing. A green tick means the code compiles for iOS. The result (`sseddume-labs-ios-unsigned`) cannot be installed on a phone.
- **Part 2, needs an Apple Developer account (99 USD a year):** when the 4 Apple secrets are saved, the same run signs the app and sends it to **TestFlight**, Apple's way to install test apps on iPhones.
  1. Enroll at developer.apple.com/programs (Apple checks your details; it can take a day or more).
  2. App Store Connect > **Apps** > **+** > New App: Platform iOS, name Sseddume Labs, language English, **Bundle ID `com.sseddume.sseddumeLabs`** (pick it from the list; it appears after the first signed build, or register it under Certificates, Identifiers & Profiles > Identifiers), any SKU.
  3. App Store Connect > **Users and Access** > **Integrations** > **App Store Connect API** > Team Keys > **Generate API Key**, name `github`, access **Admin**. Write down the **Key ID** and the **Issuer ID**, and download the `.p8` file (Apple lets you download it only once).
  4. Find your **Team ID** (developer.apple.com > Membership details).
  5. GitHub > Settings > Secrets and variables > Actions, add: `ASC_KEY_ID`, `ASC_ISSUER_ID`, `APPLE_TEAM_ID`, and `ASC_KEY_P8` = the whole text of the `.p8` file (open it in Notepad, copy everything including the BEGIN and END lines).
  6. Run **Build iOS** again. After about 10 to 30 minutes the build appears in App Store Connect > your app > **TestFlight**. Add yourself as an internal tester, install the free **TestFlight** app on the iPhone, and install Sseddume Labs from it.
- On iPhone, receipts print through AirPrint printers or are shared as PDF/WhatsApp. Bluetooth thermal printers, cash drawers and USB scanners are not available on iPhone (the camera scans barcodes). Each iPhone uses one phone place on the licence.
- GitHub counts Mac minutes at 10 times in a private repository (a public repository is free). Keep this in mind if you run it often.
- To put the app on the public App Store later, Apple reviews it: it needs a privacy page, screenshots, and an in-app way to delete an account.
- Nothing in the iOS build could be compiled here, so the first run may need one or two fixes. Send me the red step.

## What is new in 1.3
- **Special orders now have a cost.** When you create an order, enter what the item costs you (optional). You can add or fix it any time with **Set cost** on the order, and the app asks for it when you mark the order delivered. Profit = agreed price - cost, counted on the day it is delivered. The database upgrades itself (no SQL needed).
- **Profit by product** (Reports > Profit by product): every item sold from stock plus every special order item, with sales, cost, profit and margin. Choose today / 7 days / 30 days / this year / all time, search, and sort by most profit, best margin, most sold, or least profit (finds losses). Special orders are tagged. Orders with no cost are flagged because their profit looks too high.
- The profit on special orders is now inside the profit and "profit after expenses" figures on Sell and Reports.

## What is new in 1.2
- **Wrong stock entry? No need to delete the product.** Open the product, tap **History**, and on any "Stock added" line tap the three dots: **Correct this entry** (amount, cost, expiry, note) or **Cancel this entry**. The old line stays in the history (crossed out) and what you owe the supplier is adjusted. It cannot be done if part of that stock was already sold; use Count stock then.
- **Wrong unit (g / ml / pc)?** You can now change it in Edit product while the product has no real stock history. If it has, cancel its stock entries first.
- **Full-width layout on Windows** (the 1000 px limit of 1.1 is gone): a menu on the left and the screens fill the window.

## What is new in 1.1: Sseddume Labs for Windows PC
Same app, same licences, same cloud. A shop can mix phones and PCs; each PC counts as one phone place on the licence.
- **Build it:** GitHub > Actions > **Build Windows** > Run workflow. It needs the same two secrets (`SUPABASE_URL`, `SUPABASE_ANON_KEY`). When green, open the run and download:
  - `sseddume-labs-windows-setup` = `SseddumeLabs-Setup.exe`, the easy installer (desktop icon, Start menu, uninstall). If this artifact is missing, the installer step failed; use the next one.
  - `sseddume-labs-windows` = the program folder. Unzip it and double-click `sseddume_labs.exe`.
- **Receipt printer:** in Sell, tap the printer icon. Choose the printer (thermal receipt printers print directly, normal printers use the Windows driver), the paper width is detected, then tap **Print a test receipt**. Both | marks should show at the paper edges. You can also turn on auto-print after every sale, paper cut and the cash drawer.
- **USB barcode scanner:** just scan on the Sell screen. It works like a keyboard; the app recognises scans by speed.
- **Backups:** every day the PC keeps a copy of the shop data (the last 14 days) in the app's folder under `AppData\Roaming`. Errors are written to a small log file next to it.
- **Printer settings** are saved per PC in `%APPDATA%\SseddumeLabs\printer.json` and are never synced.
- On a wide window (a PC, or a tablet on its side) the menu moves to the left and the screens fill the window.
- Nothing in the Windows files could be compiled here. The first Windows build is the real test: if it goes red, open the red step ("Show the real error") and send me a screenshot.

## What is new in 0.9
- **Licences from plain words.** On the Create-shop screen: type the installer password, then the plan in words (`1 owner 2 workers`, `owner and 5 staff, 8 phones, 1 year`) and tap **Make licence**. The key fills in by itself (or just leave it empty and it is made when you tap Create). Phones default to owner + workers; add "N phones" to change it; add "N months/years" to set an end date.
- **Official SSEDDUME LABS logo** (the website's hexagon mark) is in the app, on the sign-in screens and as the phone's launcher icon.
- **Support line** (WhatsApp +256 702 925 555 and the Channel, same as the website) is on the welcome and sign-in screens, in More, and in the licence messages.

## What is new in 0.8: licences + installer password (copied from TUKOLE v10)
Nobody can create a business unless they have **both** a licence key you made **and** your installer master password. The server checks them, so a phone cannot fake it.
- **Installer master password:** only you know it. It is stored hashed in the database and can never be read back. Set it with `select public.set_installer_password('...');` (see the bottom of `server/03_licenses.sql`).
- **Licence key per customer:** you insert one row per customer. One licence = one business. A plan sets the limits: **STARTER_3** = owner + 2 workers on 3 phones, **PRO_6** = owner + 5 workers on 6 phones.
- **Suspend / expire / renew:** one line of SQL. A business whose licence is blocked can no longer sync, and its workers cannot sign in on new phones.
- **Phone seats:** each phone that signs in takes a seat for 14 days since last use. An extra phone is refused (the owner is always allowed).
- **Installer recovery** (on the sign-in screen): licence key + installer password sets a new owner password. Use it for a forgotten password or a new owner phone.
- **Wrong tries are limited:** 8 per licence key, 8 per phone address and 30 overall, per 15 minutes.
- **"Use on this phone only" is removed.** Every new business is a licensed cloud business. Phones that already have a phone-only shop keep working, and the owner can connect it to the cloud (More > Connect to cloud) with a licence key + the installer password.
- Shops that already existed get a `LEGACY-<shop code>` licence (Pro plan) automatically, so nobody is locked out. Change or suspend it like any other.
- The build still stops if `SUPABASE_URL` / `SUPABASE_ANON_KEY` are missing.
- **To update:** run `server/03_licenses.sql`, re-deploy `server/02_team_admin.ts` (Verify JWT stays OFF; the `ACTIVATION_CODE` secret is no longer used), set the installer password, create licences, upload the project, install the new APK over the old one.
- Honest limits: a phone that is already signed in keeps its local data and can keep selling offline after a suspension (sync stops). Seats are recorded when a phone signs in, so a modified app could skip the phone-limit check, but it cannot get past the licence check, because that is in the database.

## Updating from an earlier build (no data loss)
1. Unzip this project and upload **all of its contents** to the same repo on `main` (Add file > Upload files), overwriting the old files. Keep the same repo and the same four secrets.
2. Wait for **Actions > Build Android APK** to turn green, then download `sseddume-labs-apk`.
3. Install the new APK **over** the old app. Do not uninstall. The database upgrades itself (new tables for suppliers); existing products, stock, sales, orders and expenses stay.

## The scanner fix is now built in
The camera failure ("Attempt to invoke virtual method ... on a null object reference") was R8 renaming the camera/barcode library classes in release builds. `tool/patch_android.py` now writes the keep rules (`mobile_scanner`, `mlkit`, `camerax`) and wires them into every build automatically, and it turns code shrinking off. **You no longer need to add any keep rules by hand.** If you added a `proguard-rules.pro` or edited the workflow yourself, uploading this version simply replaces it with the same rules.
The build stops with a clear error if the rules or the camera permission are missing, so a broken scanner cannot be shipped by accident.

## If a build fails
Open the failed run in **Actions**. A step named **"Show the real error"** now appears at the bottom and prints the exact cause in a few lines. Send Claude a screenshot of that step.

## What is new in 0.6: cloud sync
- **Every phone of a shop shares the same data** (products, stock, sales, credit, orders, expenses...) through Supabase. Workers log in with **shop code + username + password** on their own phones. Everything still works offline and catches up when the internet returns.
- Set-up steps are in the "Sseddume Labs: Supabase and go-live guide" document. The server files are in the `server/` folder of this zip (`01_setup.sql`, `02_team_admin.ts`).
- Two GitHub secrets switch cloud mode on: `SUPABASE_URL` and `SUPABASE_ANON_KEY` (put your project's **publishable key** in the second one). Without them the app builds as a phone-only app, exactly as before.
- Owner: Settings > **Connect shop to the cloud** uploads everything already on the phone. More > Team creates worker accounts in the cloud (passwords 6+ characters).
- A cloud icon on the Sell screen shows whether everything is saved; More shows the details.
- Database upgrades itself to version 5 on install (your data stays).

## What was new in 0.5
- **Scan to add stock** (Products > the box icon): scan an item, enter quantity, cost, optional supplier and expiry, save, scan the next one. A code that is not yet in the shop offers **Create new product** (the code is linked, so no label is needed) or **Link to a product**.
- **Label queue** (Products > the QR icon): products wait here to be printed together, with optional price on the label. Stock-in and new products without a code add themselves to the queue. Filter **No label yet** shows what still needs a QR code.
- **Expiry dates** on stock, with an "expired or expiring soon" list, product tags and a warning when selling.
- **Close cash drawer** (More): starting cash + cash in - cash out, count the drawer, and the difference is recorded.
- **Per-worker permissions** (More > Team > tap a worker > Permissions).
- **Sell screen:** today's numbers for owner/managers, low-stock banner with Restock, quick amount buttons (10 g, 50 g, 100 g...), **Sell now (cash)** in one tap, Receipts list with Print (57 mm receipt printer or PDF) and WhatsApp.
- **Credit due dates** and an Overdue list; **owner setting** to block selling more than the stock shows.
- **Report as PDF** to send on WhatsApp; **OLED black** and **High contrast** themes; **Kiswahili** language.
- Database upgrades itself to version 4 on install (your data stays).

## What was new in 0.4 (build fix: the Android build file no longer uses the removed proguard-android.txt)
- **QR labels, printed or sent as a PDF.** Products > tap a product > **Print labels** (or the QR icon at the top for all products). Choose how many labels, **QR code** or **Barcode**, then:
  - **Send PDF (WhatsApp)** opens the phone's share sheet. Pick WhatsApp (or email, Drive...) and send the PDF to any phone, shop or cyber cafe that has a printer.
  - **Print** opens the phone's own print screen (printer, or Save as PDF).
- Print on A4 sticker paper (27 labels per page) and cut along the grey lines. QR is the default because it scans fastest and best from small, scratched or curved stickers. The 13-digit number is printed beside it so a worker can type it if a label is damaged.
- The product screen now shows the QR code on screen too.

## What was new in 0.3
- Themes: Phone setting / Light / Dark, plus six colours (More > Settings > Appearance). Each phone keeps its own choice.
- Suppliers: add suppliers, record stock bought on credit or paid now (cash / MoMo / Airtel / bank), pay suppliers later, see what you owe. Cash paid to suppliers now reduces "Cash in minus cash out" in Reports.
- Tap any sale in Reports to see its receipt and send it again on WhatsApp (also works for cancelled sales).
- Stock History for each product (who added, sold, cancelled or counted it).
- Edit a customer's name, phone and credit limit. "Send reorder list" on WhatsApp from Reports.
- Fixes: a crash when a worker closed Settings, stale search/report results, duplicate units.

## Known limits
- Data is stored on each phone only (no sync yet). Uninstalling the app erases it. Treat this build as a pilot on one phone per shop.
- Worker accounts exist only on the phone where the owner made them until sync arrives. There is no password recovery for the owner yet.
- Not built yet: sync between phones, live MTN/Airtel collection, Windows version.
- The Luganda text is a first draft and needs a native speaker's review (`lib/core/strings.dart`).
