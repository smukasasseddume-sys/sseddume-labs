# Sseddume Labs: setup guide (build 1.5)

## What is new in 1.5

### More units
- The smallest unit of a product can now be **bottle, tin, sachet, packet, sack, bag, box, bunch**, or **any name you type** ("Other unit..."), as well as g / ml / pc.
- Bigger units still work as before (crate = 24 bottles, dozen = 12 pieces...). Only g and ml show as kg / L; everything else is simply counted ("5 bottles").
- A unit cannot be changed once a product has real stock history (same rule as before).

### Services
- When adding a product choose **Goods** or **Service** (a repair, delivery, an hour of work). A service has **no stock, no cost price, no reorder level and no oversell check**; it sells in one tap.
- Services cannot be stocked-in or counted, and their sales leave no stock movement. Profit on a service is the full price.
- With EFRIS on, services are registered with URA as services (goods type 102).

### Discount window
- On the Sell screen: the **%** button on a cart line (discount that line) and **Add discount** in the checkout window (discount the whole sale). Take off an **amount** or a **percent**, with an optional reason.
- The price left is rounded like all shop prices and never goes below 1 UGX. A whole-sale discount is spread over the lines, so reports and profit stay exact per line.
- Receipts show the subtotal, the discount and the total. Reports show **Discounts given**. Every discount is written to the activity log with who gave it and why.
- **Who can give discounts:** owners and managers by default. For a cashier, the owner switches on **Give discounts** under More > Team > that worker.
- Changing the quantity of a discounted line clears its discount (it was worked out for the old quantity).
- With EFRIS on, a discount is sent to URA as URA's two-row format (the item at full price, then a negative discount row).

### Also fixed
- Counting stock could record a wrong adjustment if a sale was made while the shelf was being counted. It now works from the live stock at the moment of saving.

### To update
1. GitHub: upload everything over the old files, as before.
2. Supabase > Edge Functions > **team-admin**: paste the new `server/02_team_admin.ts` and deploy (it must know the new "discount" permission, otherwise the owner's choice for a cashier is dropped).
3. If you use EFRIS: paste the new `server/04_efris.ts` into the **efris** function and deploy (services, discounts).
4. No SQL to run. Update **every** phone and PC to 1.5: an older build does not know the new fields and can overwrite them when it syncs.

---

## Earlier: build 1.4

## What is new in 1.4

### Cash drawer (Windows PC)
- **Opens the moment a sale is saved**, before URA and the printer are waited for, so change can be given at once.
- **It no longer depends on auto-print.** Before, it only opened as part of printing a receipt. Now: Receipt printer > Cash drawer > **Never / Cash sales / Every sale**. "Cash sales" (recommended) does not open the drawer for MoMo, Airtel, bank or credit-only sales. A PC that had the old switch on is moved to "Cash sales".
- **Reprinting a receipt or printing the test receipt no longer opens the drawer.**
- **Pin 2 / Pin 5 and pulse length** are settings, for drawers that ignore the default.
- **No sale button** (the cash-register icon on Sell, and on Close cash drawer): opens the drawer with a reason, and every use is written to the activity log.
- The drawer pulse is a thermal-printer command, so the printer must be in thermal (direct) mode; the settings screen warns if it is not. Phones cannot open a drawer.

### URA EFRIS (fiscal receipts)
Every sale is sent to Uganda Revenue Authority; the receipt then shows the **FDN, verification code, VAT included and a QR code**. URA's private key never reaches a phone: it lives encrypted on your Supabase server, and phones only send "this sale" and get "this FDN" back.

**One-time server setup (about 10 minutes)**
1. Supabase > SQL Editor: run `server/04_efris.sql`.
2. Supabase > Edge Functions > new function named exactly **efris**, paste `server/04_efris.ts`, deploy with **Verify JWT OFF** (like team-admin).
3. Edge Functions > Secrets: add **EFRIS_MASTER_KEY** = a long random text (40+ characters). Keep a copy somewhere safe. Lose it and every shop must upload its certificate again.

**Per shop**
1. The shop must be registered for EFRIS with URA, with a device number, and have downloaded its certificate (.pfx / .p12) and password from the EFRIS portal. Start with URA's TEST (sandbox) account.
2. Update every phone and PC to 1.4 (all of them: an old build does not know the new fields).
3. Owner: More > **URA EFRIS**. Choose Test, fill in TIN, device number and names, set the default **URA commodity category** and **measure-unit code** (look them up in the portal's dictionary), choose the certificate file, enter its password, **Save**, then **Test connection**.
4. Switch **Send every sale to URA** on. Products get a tax category on the product screen (VAT 18% by default, or zero-rated / exempt) and can have their own commodity category and unit.
5. Make a test sale. When it works against the test server, switch to Live.

**How it behaves**
- A sale is sent right after payment (a "please wait" shows for at most 20 seconds). If URA or the internet is down, the receipt prints "Fiscal receipt pending" and the sale is **sent again automatically** every 45 seconds. Reprint it from Receipts once it shows "URA ✓".
- Products are registered with URA with their first sale, or all at once with **Register products with URA**.
- If URA **refuses** a sale (for example a missing category), it shows under **Sales not finished** with URA's reason. Fix the product or settings, then tap the refresh icon.
- Only the phone that made the sale sends it, so two phones never send the same sale twice.

**Not done yet (be aware before going live)**
- **Voiding a sale URA already has does not cancel it at URA.** The app warns, puts the stock back and marks the sale "credit note needed". The credit note must be raised on the EFRIS portal for now.
- **Stock is not sent to URA** (URA's stock-in / stock-adjust interfaces). If URA refuses sales because it thinks stock is zero, tell me and this is the next piece.
- **Special orders are not sent to URA.** Only normal sales from the Sell screen are. A special order that is delivered is also a taxable sale, so it still needs to be fiscalised on the EFRIS portal for now.
- Sales are retail (buyer is a consumer). Business buyers with a TIN need a buyer field on the checkout screen.
- The sale's id (36 characters) is used as URA's reference number; if URA's test server rejects it as too long, tell me.
- This was written from URA's published interface and tested against a stand-in that does the real encryption and signature checks, **not against URA itself**. If URA's test server rejects something (invoice kind, industry code, unit codes), the **Advanced** section holds those values, and `server/04_efris.ts` has all URA constants at the top.
- Discounts and services are sent to URA in the format of URA's published interface (discount flags 1 / 0, goods type 102). Check one discounted sale and one service in the sandbox.
- Nothing in the app could be compiled here: the first build is the real test. Send a screenshot of the "Show the real error" step if it goes red.

---

## Earlier: build 1.3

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
