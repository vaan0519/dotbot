import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;

/// Read-only Gmail through "Sign in with Google" (OAuth) and the Gmail API.
/// No password is ever stored; Google gives the app a short-lived token for
/// the gmail.readonly scope only.
class Gmail extends ChangeNotifier {
  static const scope = 'https://www.googleapis.com/auth/gmail.readonly';
  static const _s = FlutterSecureStorage();
  static const _kClient = 'gmail_web_client_id';

  GoogleSignInAccount? account;
  String? email; // remembered across launches
  bool _inited = false;

  Future<String?> webClientId() => _s.read(key: _kClient);
  Future<void> setWebClientId(String? v) async {
    if (v == null || v.trim().isEmpty) {
      await _s.delete(key: _kClient);
    } else {
      await _s.write(key: _kClient, value: v.trim());
    }
    _inited = false; // re-initialise with the new id
  }

  Future<void> load() async {
    email = await _s.read(key: 'gmail_email');
    notifyListeners();
  }

  Future<void> _init() async {
    if (_inited) return;
    final id = await webClientId();
    await GoogleSignIn.instance.initialize(serverClientId: id);
    _inited = true;
  }

  /// Interactive sign-in + permission to read mail.
  Future<void> signIn() async {
    await _init();
    final acc = await GoogleSignIn.instance.authenticate(scopeHint: const [scope]);
    await acc.authorizationClient.authorizeScopes(const [scope]);
    account = acc;
    email = acc.email;
    await _s.write(key: 'gmail_email', value: acc.email);
    notifyListeners();
  }

  Future<void> signOut() async {
    try {
      await _init();
      await GoogleSignIn.instance.disconnect();
    } catch (_) {}
    account = null;
    email = null;
    await _s.delete(key: 'gmail_email');
    notifyListeners();
  }

  bool get connected => email != null;

  Future<String> _token() async {
    await _init();
    account ??= await GoogleSignIn.instance.attemptLightweightAuthentication();
    final acc = account;
    if (acc == null) throw Exception('Gmail sign-in expired. Sign in again in AI settings › Email.');
    final z = await acc.authorizationClient.authorizationForScopes(const [scope]) ??
        await acc.authorizationClient.authorizeScopes(const [scope]);
    return z.accessToken;
  }

  /// The newest [count] inbox messages as readable text.
  Future<String> read(int count, {bool unreadOnly = false, void Function(String)? log}) async {
    final token = await _token();
    final h = {'Authorization': 'Bearer $token'};
    log?.call('Reading Gmail for $email');
    final q = Uri.https('gmail.googleapis.com', '/gmail/v1/users/me/messages', {
      'maxResults': '$count',
      'labelIds': 'INBOX',
      if (unreadOnly) 'q': 'is:unread',
    });
    final r = await http.get(q, headers: h).timeout(const Duration(seconds: 20));
    if (r.statusCode != 200) throw Exception('Gmail error ${r.statusCode}: ${_err(r.body)}');
    final ids = ((jsonDecode(r.body)['messages'] as List?) ?? []).map((m) => m['id'] as String).toList();
    if (ids.isEmpty) return unreadOnly ? 'No unread emails.' : 'The inbox is empty.';
    final out = StringBuffer();
    for (final id in ids) {
      final m = await http
          .get(
              Uri.https('gmail.googleapis.com', '/gmail/v1/users/me/messages/$id', {
                'format': 'metadata',
                'metadataHeaders': ['From', 'Subject', 'Date'],
              }),
              headers: h)
          .timeout(const Duration(seconds: 20));
      if (m.statusCode != 200) continue;
      final j = jsonDecode(m.body);
      final headers = {
        for (final x in (j['payload']?['headers'] as List? ?? [])) (x['name'] as String).toLowerCase(): x['value'] as String
      };
      final unread = (j['labelIds'] as List? ?? []).contains('UNREAD');
      out.writeln('From: ${headers['from'] ?? ''}\nDate: ${headers['date'] ?? ''}\n'
          'Subject: ${headers['subject'] ?? ''}${unread ? ' (unread)' : ''}\n'
          '${_unescape(j['snippet'] ?? '')}\n---');
    }
    return out.toString().trim();
  }

  static String _err(String body) {
    try {
      return jsonDecode(body)['error']['message'];
    } catch (_) {
      return body.length > 200 ? body.substring(0, 200) : body;
    }
  }

  static String _unescape(String s) => s
      .replaceAll('&#39;', "'")
      .replaceAll('&quot;', '"')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>');
}

final gmail = Gmail();
