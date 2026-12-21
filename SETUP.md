# Sseddume Labs: setup guide (build 1.8)

## What is new in 1.9.6: stocking by the carton
Fixed: on Add stock, "Cost of one" now means one of the unit you tick. 10 cartons at 10,000 is 100,000, not 1,200,000. The sums box also shows what each bottle cost. No database or server change: build and install over the old app.

## What is new in 1.9.5: one standard receipt
Every receipt (on screen, on a roll, as PDF, on WhatsApp, new sale or reprint) is now built the same way from the saved sale: shop name, phone and address, a receipt number (e.g. R261220-7K2F), date, cashier and customer, the goods with `2 x 85,000`, subtotal, discount, total, how it was paid, the URA proof, and your own closing line. Owners set the phone, address and closing line on More > shop settings. No server change.

## All the secrets in one place (Supabase > Edge Functions > Secrets)
| Secret | What for |
|---|---|
| `MOMO_AIRTEL_NUMBER`, `MOMO_MTN_NUMBER`, `MOMO_NAME` | what clients are told to pay (e.g. `merchant code 7352936`), and the business name they will see |
| `MOMO_LISTENER_KEY` | long random password that the SMS forwarder app uses to talk to `momo-sms` |
| `FLW_SECRET_KEY`, `FLW_SECRET_HASH`, `PAY_REDIRECT_URL` | only when Flutterwave is switched on later |
| `EFRIS_MASTER_KEY` | protects the URA (EFRIS) details saved for each shop |
Supabase adds the others (`SUPABASE_URL` and the service key) by itself.

## What is new in 1.9.4: stocking sums, stock total, paying plans
1. SQL Editor: run `server/09_licence_cleanup.sql`, then follow the two steps written at the top of it. Step 1 lists every licence that never ends. Step 2 moves all of them to the paid plans (3 free days, then they choose a week, month, 3-month or year plan), except the keys you list as lifetime. Do not run step 2 before you have listed your real lifetime keys.
2. Redeploy `05_pay.ts` (adds the 3-month plan: 11 weeks' price).
3. Build 1.9.4. Stocking now has a calculator button beside the money boxes, "Cost of one" and "total cost" fill each other in, and a box shows cost per piece, what the delivery is worth when sold and the profit. The Products page shows the whole shop's stock worth.

## What is new in 1.9.3: backups, control room, payment history
1. Supabase: run nothing new in SQL. Deploy `server/08_admin_stats.ts` as a function named `admin-stats` (Verify JWT OFF) and redeploy `05_pay.ts`.
2. Your control room: open `tools/admin_dashboard.html` in any browser (or upload it to any free web host). Paste the `admin-stats` link and your installer password. It shows every licence, who is expiring, payments, unclaimed MoMo/Airtel money and URA errors, and refreshes every minute. It only reads; nothing can be changed from it.
3. Owners: More > "Save a backup copy" saves one file to Google Drive, the SD card or Downloads (the phone asks where). More > "Restore from a backup" brings it back. Ask owners to save one every week.
4. Clients: Pay screen > "Payment history".
5. Tests: `python3 tests/run_tests.py` (also runs by itself on GitHub in the "Server tests" workflow).

## What is new in 1.9.2: workers, speed
1. SQL Editor: run `server/07_realtime_members.sql` (a suspension or a changed permission now reaches the worker's phone within a second).
2. Build and install 1.9.2 on every phone and PC.

## What is new in 1.9.1: pay to your MTN / Airtel number
1. SQL Editor: run `server/06_momo.sql`.
2. Deploy `server/06_momo_sms.ts` as a function named `momo-sms` (Verify JWT OFF) and redeploy `05_pay.ts`.
3. Secrets: `MOMO_LISTENER_KEY` (long random text), `MOMO_MTN_NUMBER`, `MOMO_AIRTEL_NUMBER` (leave one empty if unused), `MOMO_NAME`.
4. On the phone holding the SIM, install an SMS-to-URL forwarder app and POST every SMS (sender as `from`, message as `text`) to `https://YOUR-PROJECT-REF.supabase.co/functions/v1/momo-sms?k=MOMO_LISTENER_KEY`. Keep that phone on, charged and online.
5. SMS that could not be read are ignored; read ones sit in the `momo_sms` table (used_ref empty = not yet claimed). Compare with your MoMo statement now and then.
When Flutterwave is ready, set `cardEnabled = true` in `lib/cloud/pay_client.dart`.

## What is new in 1.9: weekly plans, 3-day trial, DStv-style lock
1. Supabase > SQL Editor: run `server/05_payments.sql` again.
2. Edge Functions: paste and redeploy `server/02_team_admin.ts` (team-admin) and `server/05_pay.ts` (pay).
3. Upload to GitHub, build, install over the old app.

EFRIS: also redeploy `server/04_efris.ts`. Voided sales now apply for a URA credit note (T110) from the owner or manager phone, which URA must approve.

Per shop, per week: up to 2 workers 5,000; up to 5 workers 10,000; each extra worker 2,000. Month = 4 weeks' price, year = 44 weeks' price.

## What is new in 1.8: clients pay by MTN MoMo, Airtel Money or card, and the licence switches on by itself

**How it works (nothing heavy inside the app)**
1. The client taps **More > Subscription** (or **Pay for this licence** on the Create-shop screen, or **Licence ended? Pay to renew** on the login screen) and picks 1, 3, 6 or 12 months.
2. The app asks your server for a payment link and opens it. The **payment provider's own page** shows the MTN / Airtel prompt. The app never sees a PIN or a secret key.
3. When the money arrives the provider tells your server. The server **asks the provider again to be sure**, checks the amount, then adds the months to the licence. The app screen changes to "Active until ..." by itself.
4. Paying early never wastes days: the months are added on top of what is left.

**One-time setup (about 20 minutes)**
1. **Supabase > SQL Editor:** run `server/05_payments.sql`.
2. **Set your prices.** The numbers in the comments at the bottom of that file are EXAMPLES. Change them, then run the `insert into public.pay_prices ...` part in a new query. Until you do, clients see "Prices are not set".
3. **Supabase > Edge Functions:** make a new function named exactly **pay**, paste `server/05_pay.ts`, deploy with **Verify JWT OFF**.
4. **Supabase > Edge Functions > team-admin:** paste the new `server/02_team_admin.ts` and deploy (it adds "pay first" licences).
5. **Flutterwave** (flutterwave.com, create a business account; start in **Test mode**):
   - Settings > API keys: copy the **Secret key**.
   - Settings > Webhooks: Webhook URL = `https://YOUR-PROJECT-REF.supabase.co/functions/v1/pay`. In **Secret hash** type a long random text you make up (and keep a copy).
   - Make sure **Mobile money (Uganda)** and **Card** are switched on for your account.
6. **Supabase > Edge Functions > Secrets:** add `FLW_SECRET_KEY` (the secret key), `FLW_SECRET_HASH` (the same text you typed as Secret hash). Optional: `PAY_REDIRECT_URL` = a page on your website to show after paying (default is your WhatsApp link).
7. Upload everything to GitHub as usual, build, install version 1.8 on the phones.
8. **Test with Flutterwave's test mode first**, then switch the secrets to your **live** key and the live webhook. Going live needs Flutterwave to approve your business.

**New client who pays before they start ("pay first")**
- In the installer console tap **New licence** and add the words **pay first**: `1 owner 2 workers, pay first`.
- Give the client the licence key (and the installer password, as before). The licence starts switched off.
- On Create-shop the client types the key, taps **Pay for this licence**, pays, goes back and taps Create. The months they paid for start from the payment.

**Seeing who paid:** run the query in step 2 of the comments in `05_payments.sql`.

**Safety rules built in**
- The price is worked out on the server from your price list. A modified app cannot pay less.
- A payment only counts after the server has asked the provider and the amount and currency match. A wrong amount is kept for you to check (note on the payment) and the licence is NOT extended.
- The same payment can never add months twice.
- If YOU suspended a licence on purpose, a payment is kept and months are added, but it is **not** switched back on. The payment note tells you.
- A licence with no end date (like the LEGACY ones) cannot be paid for. The app says so.
- Payment attempts are limited per phone address.

**Be aware before going live**
- Nothing here could be compiled or run against Flutterwave from here. It was written from Flutterwave's published v3 interface (hosted payment link, `verif-hash` webhook, verify by reference). The first test payment is the real test. If Flutterwave only gives your account v4 keys, only the two functions `createLink` and `verifyTx` in `05_pay.ts` need changing.
- Texts are in English for now. Swahili and Luganda fall back to English until translated (keys start with `pay_`).
- Fees: the provider takes its charge from each payment. Check Flutterwave's Uganda rates and set your prices with that in mind.
- Refunds, receipts by email and a payment history screen inside the app are not built.

---

# Sseddume Labs: setup guide (earlier builds)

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
