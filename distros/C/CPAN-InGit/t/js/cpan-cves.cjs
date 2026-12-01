'use strict';
const assert = require('node:assert/strict');
const {readFileSync} = require('node:fs');
const vm = require('node:vm');
const context = vm.createContext({});
vm.runInContext(readFileSync(process.argv[2], 'utf8'), context);
const cves = context.CPANInGitCves;
const compare = (a, b) => cves.compareVersions(cves.parseVersion(a), cves.parseVersion(b));

for (const [a, b, expected] of [
  ['1.002003', 'v1.2.3', 0], ['1.23', 'v1.23.0', 1], ['1.23', 'v1.230.0', 0],
  ['1.002_003', '1.002003', 0], ['1.00_01', '1.0001', 0], ['1.00_01', '1.001', -1],
  ['1.2', '1.10', 1], ['v1.2', 'v1.10', -1], ['1.2.0.0', 'v1.2', 0],
  ['1.999999999999', '2.0', -1], ['0.000001', '0.00001', -1],
  ['v1.99999999999999999999', 'v1.99999999999999999998', 1], ['1.', '1.0', 0]
]) {
  assert.equal(compare(a, b), expected, `${a} compared with ${b} using Perl rules`);
}
assert.throws(() => cves.parseVersion('undef'));
assert.throws(() => cves.parseVersion('1_01'));
assert.throws(() => cves.parseVersion('v1_01'));
assert.throws(() => cves.parseVersion('1.2;alert(1)'));

const row = (version, moduleVersion = '99', distribution = 'Example', extension = 'tar.gz') =>
  ({name: 'A::Bundled::Module', version: moduleVersion, path: `L/LO/LOCAL/${distribution}-${version}.${extension}`});
const feed = ranges => cves.parseFeed(JSON.stringify({Example: [{cpansa_id: 'CPANSA-Example-Test',
  cves: ['CVE-2026-0001'], affected_versions: ranges}]}));
for (const [range, version, affected] of [
  ['<1.20', '1.19', true], ['<1.20', '1.20', false], ['<=1.20', '1.20', true],
  ['>1.20', '1.20', false], ['>1.20', '1.21', true], ['>=1.20', '1.20', true],
  ['=1.20', '1.200', true], ['==1.20', '1.21', false], ['!=1.20', '1.21', true],
  [' >= 1.00, < 2.00 ', '1.50', true], ['>=1.00,<2.00', '2.00', false],
  ['>=1.00,<2.00', '0.99', false], ['=v1.2.3', '1.002003', true],
  ['<=1.00_01', '1.00_02', false]
]) {
  assert.equal(cves.findAdvisories(feed([range]), row(version)).length > 0, affected, `${version}: ${range}`);
}
assert.equal(cves.findAdvisories(feed(['<1.00', '>=2.00,<3.00']), row('2.50')).length, 1, 'alternatives are ORed');
assert.equal(cves.findAdvisories(feed(['<1.00', '>=2.00,<3.00']), row('1.50')).length, 0);
assert.equal(cves.findAdvisories(feed([]), row('99')).length, 1, 'no ranges means all releases, as in Test::CVE');
assert.equal(cves.findAdvisories(feed(['<2']), row('1', '99')).length, 1, 'compares distribution release, not module version');
assert.equal(cves.findAdvisories(feed(['<2']), row('3', '0.01')).length, 0);
assert.equal(cves.findAdvisories(feed(['<2']), row('1', '1', 'Different')).length, 0, 'does not match an unrelated distribution');
assert.equal(cves.findAdvisories(feed(['<2']), row('1.01_01-TRIAL', '1', 'Example', 'zip')).length, 1);
const prefixed = cves.parseFeed('Warning: example\n' + JSON.stringify({Example: [{version_range: ['<2'], cve_id: 'CVE-2026-0002'}]}));
assert.equal(cves.findAdvisories(prefixed, row('1')).length, 1, 'reads warning prefixes and alternate range fields');

// The CPANSA::DB format, which says when it was generated
const day = 86400000, now = Date.UTC(2026, 10, 30);
const db = epoch => cves.parseFeed(JSON.stringify({meta: {epoch}, module2dist: {Example: 'Example'}, dists: {
  Example: {main_module: 'Example', advisories: [{id: 'CPANSA-Example-2025-01', cves: ['CVE-2025-0001'],
    reported: '2025-01-02', affected_versions: ['<1.02'], fixed_versions: ['>=1.02']}]},
  Clean: {main_module: 'Clean'}}}));
const fresh = db((now - day) / 1000);
assert.equal(cves.findAdvisories(fresh, row('1.00')).map(advisory => advisory.ids.join(' ')).join(', '),
  'CVE-2025-0001 CPANSA-Example-2025-01', 'reads the CPANSA::DB format');
assert.equal(cves.findAdvisories(fresh, row('1.02')).length, 0);
assert.equal(cves.findAdvisories(fresh, row('1', '1', 'Clean')).length, 0, 'distribution without advisories');
assert.equal(fresh.dataDate, now - day, 'date is the generation time, not the newest report');
assert.equal(cves.staleWarning(fresh, now), null, 'a recent database is not out of date');
assert.equal(cves.staleWarning(db((now - 45 * day) / 1000), now),
  'The CVE list may be out of date: its newest update is from 2026-10-16 (45 days ago).');
assert.throws(() => cves.parseFeed('{"dists":{"Example":[]}}'));
// The older feed doesn't say, so the newest report stands in for that
const dated = reported => cves.parseFeed(JSON.stringify({Example: [{reported}, {reported: 'soon'}, {reported: '2019-01-01'}]}));
assert.equal(cves.staleWarning(dated('2026-11-20'), now), null);
assert.equal(cves.staleWarning(dated('2026-07-16'), now),
  'The CVE list may be out of date: its newest advisory is from 2026-07-16 (137 days ago).');
assert.match(cves.staleWarning(feed(['<2']), now), /no dates/);
assert.throws(() => cves.parseFeed('Not JSON'));
assert.throws(() => cves.parseFeed('{"error":"Not a feed"}'));
assert.equal(cves.findAdvisories(feed(['<2; process.exit(0)', '<1']), row('5')).length, 1,
  'range syntax is parsed without eval, and an unreadable range is reported rather than hidden');
assert.equal(cves.findAdvisories(feed(['1.0.0', '1.0.2']), row('1.0.2')).length, 1, 'a bare version is that version');
assert.equal(cves.findAdvisories(feed(['1.0.0', '1.0.2']), row('1.0.3')).length, 0);
