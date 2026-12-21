// Helpers for tests against a local regtest monerod (MONEROD_URL).

import 'dart:convert';
import 'dart:io';

/// A valid mainnet address that belongs to none of the test groups (the
/// Monero General Fund). Filler blocks are mined to it.
const elsewhere =
    '44AFFq5kSiGBoZ4NMDwYtN18obc8AemS33DBLWs3H7otXft3XjrpDtQGv7SqSsaBYBb98uNbr2VBBEt7f2wfn3RVGQBEP3A';
const xmr = 1000000000000;

final nodeUrl = Platform.environment['MONEROD_URL'];
final loginNodeUrl = Platform.environment['MONEROD_LOGIN_URL'];

Future<Map<String, dynamic>> rpc(String url, String method,
    [Map<String, dynamic> params = const {}, String? curlLogin]) async {
  final body = jsonEncode(
      {'jsonrpc': '2.0', 'id': '0', 'method': method, 'params': params});
  // curl handles digest authentication for the harness's own calls.
  final result = await Process.run('curl', [
    '-sS',
    '--fail',
    if (curlLogin != null) ...['--digest', '-u', curlLogin],
    '-H',
    'Content-Type: application/json',
    '-d',
    body,
    Uri.parse(url).resolve('json_rpc').toString(),
  ]);
  if (result.exitCode != 0) throw StateError('rpc $method: ${result.stderr}');
  final decoded = jsonDecode(result.stdout as String) as Map<String, dynamic>;
  if (decoded['error'] != null)
    throw StateError('rpc $method: ${decoded['error']}');
  return decoded['result'] as Map<String, dynamic>;
}

Future<int> height(String url, [String? login]) async =>
    (await rpc(url, 'get_block_count', {}, login))['count'] as int;

Future<void> mine(String url, int blocks, String address,
    [String? login]) async {
  await rpc(url, 'generateblocks',
      {'amount_of_blocks': blocks, 'wallet_address': address}, login);
}
