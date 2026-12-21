import 'package:flutter/foundation.dart';
import '../cloud/cloud_auth.dart';
import '../cloud/cloud_config.dart';
import '../cloud/sync_engine.dart';
import '../data/models.dart';
import '../data/repo.dart';
import '../data/sync_repo.dart';
import 'strings.dart';
import 'util.dart';

class AppState extends ChangeNotifier {
  bool ready = false;
  bool needsSetup = false;
  bool localChosen = false; // "use on this phone only" picked on the welcome screen
  bool cloudLinked = false; // this phone belongs to a cloud shop
  String shopCode = '';
  String lang = 'en';
  String shopName = '';
  int rounding = 50;
  String themeMode = 'system'; // system | light | dark | black | contrast
  int openingFloat = 0;
  bool blockOversell = false;

  /// How the business sells: 'retail', 'wholesale' or 'both' (two prices per product and a switch when selling).
  String priceMode = 'retail';
  bool get sellsBoth => priceMode == 'both';
  bool efrisOn = false; // fiscal receipts with URA EFRIS (shared by every phone of the shop)
  String efrisTin = '';
  String shopPhone = '', shopAddress = '', receiptFooter = '';
  String themeColor = 'green';
  AppUser? user;

  /// The build contains cloud settings and the cloud client started.
  bool get cloudAvailable => CloudConfig.ready;

  Future<void> init() async {
    lang = await Repo.getSetting('lang') ?? 'en';
    shopName = await Repo.getSetting('shop_name') ?? '';
    shopPhone = await Repo.getSetting('shop_phone') ?? '';
    shopAddress = await Repo.getSetting('shop_address') ?? '';
    receiptFooter = await Repo.getSetting('receipt_footer') ?? '';
    themeMode = await Repo.getSetting('theme_mode') ?? 'system';
    themeColor = await Repo.getSetting('theme_color') ?? 'green';
    openingFloat = int.tryParse(await Repo.getSetting('opening_float') ?? '') ?? 0;
    blockOversell = (await Repo.getSetting('block_oversell')) == '1';
    priceMode = _cleanMode(await Repo.getSetting('price_mode'));
    efrisOn = (await Repo.getSetting('efris_on')) == '1';
    efrisTin = await Repo.getSetting('efris_tin') ?? '';
    rounding = int.tryParse(await Repo.getSetting('rounding') ?? '') ?? 50;
    needsSetup = !(await Repo.hasOwner());
    cloudLinked = (await Repo.getSetting('cloud_shop')) != null;
    shopCode = await Repo.getSetting('cloud_shop_code') ?? '';
    final uid = await Repo.getSetting('session_user');
    if (uid != null) {
      final u = await Repo.userById(uid);
      if (u != null && u.active) user = u;
    }
    Sync.i.onRemote = reloadShared;
    Sync.i.onSuspended = logout;
    ready = true;
    notifyListeners();
    if (cloudLinked && user != null) {
      Sync.i.start();
      CloudAuth.registerDeviceQuiet(); // keeps this phone's seat fresh
    }
  }

  /// Owner switched EFRIS on or off (kept in a shared setting so every phone follows).
  Future<void> setEfris({required bool on, String? tin}) async {
    efrisOn = on;
    await Repo.setSetting('efris_on', on ? '1' : '0');
    if (tin != null) {
      efrisTin = tin;
      await Repo.setSetting('efris_tin', tin);
    }
    notifyListeners();
  }

  /// Shared settings or people changed on another phone.
  Future<void> reloadShared() async {
    shopName = await Repo.getSetting('shop_name') ?? shopName;
    shopPhone = await Repo.getSetting('shop_phone') ?? shopPhone;
    shopAddress = await Repo.getSetting('shop_address') ?? shopAddress;
    receiptFooter = await Repo.getSetting('receipt_footer') ?? receiptFooter;
    rounding = int.tryParse(await Repo.getSetting('rounding') ?? '') ?? rounding;
    openingFloat = int.tryParse(await Repo.getSetting('opening_float') ?? '') ?? openingFloat;
    blockOversell = (await Repo.getSetting('block_oversell')) == '1';
    priceMode = _cleanMode(await Repo.getSetting('price_mode'));
    efrisOn = (await Repo.getSetting('efris_on')) == '1';
    final u = user;
    if (u != null) {
      final fresh = await Repo.userById(u.id);
      if (fresh == null || !fresh.active) {
        await logout(); // the owner switched this account off
        return;
      }
      user = fresh; // new permissions apply at once
    }
    notifyListeners();
  }

  String tr(String key, [Map<String, String>? args]) {
    var s = Strings.get(lang, key);
    if (args != null) {
      args.forEach((k, v) {
        s = s.replaceAll('{$k}', v);
      });
    }
    return s;
  }

  void chooseLocal() {
    localChosen = true;
    notifyListeners();
  }

  /// Local-only shop (no cloud).
  Future<void> completeSetup({
    required String shop,
    required String name,
    required String username,
    required String password,
  }) async {
    final u = await Repo.createOwner(shop: shop, name: name, username: username, password: password);
    shopName = shop;
    needsSetup = false;
    user = u;
    await Repo.setSetting('session_user', u.id);
    notifyListeners();
  }

  Future<({String key, int workers, int devices, String? expires})> issueLicense({
    required String installer,
    required String planText,
  }) =>
      CloudAuth.issueLicense(installer: installer, planText: planText);

  /// Uses the typed licence key, or makes one from the plan in words when the key was left empty.
  Future<String> _licenseFor(String licenseKey, String installer, String planText) async {
    if (licenseKey.trim().isNotEmpty) return licenseKey.trim();
    if (planText.trim().isEmpty || installer.isEmpty) throw const AppError('fill_all');
    return (await CloudAuth.issueLicense(installer: installer, planText: planText)).key;
  }

  /// New shop in the cloud. Needs the installer password and a licence key (or a plan in words), and internet.
  /// Returns the licence key that was used (shown to the owner once, so it can be written down).
  Future<String> completeCloudSetup({
    required String licenseKey,
    String planText = '',
    required String installer,
    required String shop,
    required String name,
    required String username,
    required String password,
  }) async {
    if (password.length < 6) throw const AppError('pw_short_cloud');
    final lk = await _licenseFor(licenseKey, installer, planText);
    final localId = newId();
    final r = await CloudAuth.createShop(
      licenseKey: lk,
      installer: installer,
      shopName: shop,
      displayName: name,
      username: username,
      password: password,
      localId: localId,
    );
    await CloudAuth.signIn(r.code, username, password);
    await CloudAuth.registerDeviceQuiet();
    await Repo.setSetting('cloud_shop', r.id);
    await Repo.setSetting('cloud_shop_code', r.code);
    final u = await Repo.createOwner(
        shop: shop, name: name, username: username, password: password, id: localId, cloud: true);
    cloudLinked = true;
    shopCode = r.code;
    shopName = shop;
    needsSetup = false;
    user = u;
    await Repo.setSetting('session_user', u.id);
    notifyListeners();
    Sync.i.start();
    return lk;
  }

  /// Connect an existing local shop to the cloud: nothing is lost, everything is uploaded.
  Future<void> connectToCloud({
    required String licenseKey,
    String planText = '',
    required String installer,
    required String currentPassword,
    required String newPassword,
  }) async {
    final u = user;
    if (u == null || u.role != Role.owner) throw const AppError('cloud_not_allowed');
    if (newPassword.length < 6) throw const AppError('pw_short_cloud');
    if (!await SyncRepo.verifyPassword(u.id, currentPassword)) throw const AppError('bad_old_password');
    final lk = await _licenseFor(licenseKey, installer, planText);
    final r = await CloudAuth.createShop(
      licenseKey: lk,
      installer: installer,
      shopName: shopName,
      displayName: u.displayName,
      username: u.username,
      password: newPassword,
      localId: u.id,
    );
    await CloudAuth.signIn(r.code, u.username, newPassword);
    await CloudAuth.registerDeviceQuiet();
    await Repo.setSetting('cloud_shop', r.id);
    await Repo.setSetting('cloud_shop_code', r.code);
    await SyncRepo.rememberPassword(u.id, newPassword);
    await SyncRepo.markCloud(u.id);
    await SyncRepo.enqueueAll();
    cloudLinked = true;
    shopCode = r.code;
    final fresh = await Repo.userById(u.id);
    if (fresh != null) user = fresh;
    notifyListeners();
    Sync.i.start();
  }

  /// Log in. With the cloud: shop code + username + password (the phone remembers the shop afterwards).
  /// Without internet a phone that already belongs to the shop falls back to the remembered password.
  /// Installer recovery: sets a new owner password (licence key + installer password), then signs the owner in.
  Future<bool> recoverOwner({required String licenseKey, required String installer, required String newPassword}) async {
    if (newPassword.length < 6) throw const AppError('pw_short_cloud');
    final r = await CloudAuth.recoverOwner(licenseKey: licenseKey, installer: installer, newPassword: newPassword);
    return login(r.username, newPassword, shopCodeInput: r.code);
  }

  Future<bool> login(String username, String password, {String? shopCodeInput}) async {
    final code = cloudLinked ? shopCode : (shopCodeInput ?? '').trim().toUpperCase();
    if (cloudAvailable && code.isNotEmpty) {
      try {
        final localId = await CloudAuth.joinLogin(code, username, password);
        await SyncRepo.rememberPassword(localId, password);
        final u = await Repo.userById(localId);
        if (u == null) throw const AppError('cloud_failed');
        cloudLinked = true;
        shopCode = code;
        needsSetup = false;
        user = u;
        await Repo.setSetting('session_user', u.id);
        notifyListeners();
        Sync.i.start();
        return true;
      } on AppError catch (e) {
        if (e.key == 'bad_login') return false;
        if (e.key != 'cloud_offline' || !cloudLinked) rethrow;
        // linked phone without internet: use the remembered password below
      }
    }
    final u = await Repo.login(username, password);
    if (u == null) return false;
    user = u;
    await Repo.setSetting('session_user', u.id);
    notifyListeners();
    if (cloudLinked) Sync.i.start();
    return true;
  }

  Future<void> logout() async {
    final linked = cloudLinked;
    user = null;
    await Repo.setSetting('session_user', null);
    if (linked) {
      try {
        await Sync.i.syncNow().timeout(const Duration(seconds: 8)); // send what is waiting
      } catch (_) {}
      await Sync.i.stop();
      await CloudAuth.signOut();
    }
    notifyListeners();
  }

  Future<void> setLang(String l) async {
    lang = l;
    await Repo.setSetting('lang', l);
    notifyListeners();
  }

  Future<void> setThemeMode(String m) async {
    themeMode = m;
    await Repo.setSetting('theme_mode', m);
    notifyListeners();
  }

  Future<void> setThemeColor(String c) async {
    themeColor = c;
    await Repo.setSetting('theme_color', c);
    notifyListeners();
  }

  Future<void> setOpeningFloat(int v) async {
    openingFloat = v;
    await Repo.setSetting('opening_float', '$v');
    notifyListeners();
  }

  static String _cleanMode(String? m) => (m == 'wholesale' || m == 'both') ? m! : 'retail';

  Future<void> setPriceMode(String m) async {
    priceMode = _cleanMode(m);
    await Repo.setSetting('price_mode', priceMode);
    notifyListeners();
  }

  Future<void> setBlockOversell(bool v) async {
    blockOversell = v;
    await Repo.setSetting('block_oversell', v ? '1' : '0');
    notifyListeners();
  }

  Future<void> setShopName(String n) async {
    shopName = n;
    await Repo.setSetting('shop_name', n);
    notifyListeners();
  }

  /// What every receipt shows under the shop name, and the line at the bottom.
  Future<void> setReceiptInfo(String phone, String address, String footer) async {
    shopPhone = phone;
    shopAddress = address;
    receiptFooter = footer;
    await Repo.setSetting('shop_phone', phone);
    await Repo.setSetting('shop_address', address);
    await Repo.setSetting('receipt_footer', footer);
    notifyListeners();
  }

  Future<void> setRounding(int r) async {
    rounding = r;
    await Repo.setSetting('rounding', '$r');
    notifyListeners();
  }
}
