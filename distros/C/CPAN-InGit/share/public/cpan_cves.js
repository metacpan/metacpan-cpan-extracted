'use strict';
// The CVE list is the database of CPANSA::DB (https://github.com/briandfoy/cpan-security-advisory),
// and the older format of https://github.com/CPAN-Security/cpansa-feed is also understood.
// Range semantics follow Test::CVE:
// https://github.com/CPAN-Security/Test-CVE/blob/main/lib/Test/CVE.pm
// Range alternatives are ORed; comma-separated comparisons are ANDed.
globalThis.CPANInGitCves = (() => {
  const feedUrl = 'https://raw.githubusercontent.com/briandfoy/cpan-security-advisory/master/cpan-security-advisory.json';
  const staleAfterDays = 30;

  function parseVersion(value) {
    const original = String(value).trim();
    if (!/^(?:v?\d+(?:\.\d+)+(?:_\d+)?|v?\d+|\.\d+(?:_\d+)?|\d+\.)$/.test(original)) {
      throw new Error(`Unsupported Perl version: ${original}`);
    }
    const text = original.replace(/_/g, '');
    // Perl decimal versions group fractional digits in threes; dotted versions
    // use literal components. Thus 1.002003 == v1.2.3, but 1.23 != v1.23.
    if (text.startsWith('v') || (text.match(/\./g) || []).length > 1) {
      return text.replace(/^v/, '').split('.').map(part => BigInt(part));
    }
    const [major, fraction = ''] = text.split('.');
    const parts = [BigInt(major || '0')];
    for (let i = 0; i < fraction.length; i += 3) {
      parts.push(BigInt(fraction.slice(i, i + 3).padEnd(3, '0')));
    }
    return parts;
  }

  function compareVersions(left, right) {
    for (let i = 0; i < Math.max(left.length, right.length); i++) {
      const a = left[i] || 0n;
      const b = right[i] || 0n;
      if (a !== b) return a < b ? -1 : 1;
    }
    return 0;
  }

  function compileRange(range) {
    if (range === '*') return () => true;
    if (typeof range !== 'string' || !range.trim()) throw new Error('Invalid affected-version range');
    const conditions = range.split(',').map(condition => {
      // The database lists some affected versions one by one, without an operator
      const match = condition.trim().match(/^(<=|>=|==|!=|=|<|>|)\s*(\S+)$/);
      if (!match) throw new Error(`Unsupported affected-version range: ${range}`);
      return {operator: match[1], version: parseVersion(match[2])};
    });
    return version => conditions.every(condition => {
      const order = compareVersions(version, condition.version);
      switch (condition.operator) {
        case '<': return order < 0;
        case '<=': return order <= 0;
        case '>': return order > 0;
        case '>=': return order >= 0;
        case '!=': return order !== 0;
        default: return order === 0;
      }
    });
  }

  function parseFeed(text) {
    // Some feed revisions prefix their JSON with a plaintext warning.
    const start = text.indexOf('{');
    if (start < 0) throw new Error('Missing CPANSA JSON');
    const isObject = value => !!value && !Array.isArray(value) && typeof value === 'object';
    let data = JSON.parse(text.slice(start));
    if (!isObject(data)) throw new Error('Invalid CPANSA database');
    const index = new Map();
    // Date of the newest information: when the database was generated if it says so,
    // and otherwise the latest date on which any advisory was reported.
    index.dataDate = null;
    index.generated = false;
    let newestReport = '';
    // The feed maps every name to an array, so an object named 'dists' is the CPANSA::DB format
    if (isObject(data.dists)) {
      if (isObject(data.meta) && Number.isSafeInteger(data.meta.epoch) && data.meta.epoch > 0) {
        index.dataDate = data.meta.epoch * 1000;
        index.generated = true;
      }
      data = Object.fromEntries(Object.entries(data.dists).map(([distribution, dist]) => {
        if (!isObject(dist)) throw new Error('Invalid CPANSA distribution');
        return [distribution, dist.advisories ?? []];
      }));
    }
    for (const [distribution, entries] of Object.entries(data)) {
      if (!Array.isArray(entries)) throw new Error('Invalid CPANSA advisory list');
      const advisories = entries.map(entry => {
        if (!entry || typeof entry !== 'object') throw new Error('Invalid CPANSA advisory');
        const ranges = entry.affected_versions ?? entry.version_range ?? [];
        if (!Array.isArray(ranges)) throw new Error('Invalid affected-version list');
        // A range that can't be understood is treated as matching.  It is better to have a
        // person look at an advisory than to silently report a release as unaffected.
        let unreadable = false;
        const alternatives = [];
        for (const range of ranges) {
          try { alternatives.push(compileRange(range)); } catch { unreadable = true; }
        }
        const ids = Array.isArray(entry.cves) ? entry.cves.filter(id => typeof id === 'string') : [];
        if (typeof entry.cve_id === 'string') ids.push(entry.cve_id);
        if (typeof entry.cpansa_id === 'string') ids.push(entry.cpansa_id);
        if (typeof entry.id === 'string') ids.push(entry.id);
        if (typeof entry.reported === 'string' && /^\d{4}-\d\d-\d\d$/.test(entry.reported)
          && entry.reported > newestReport) newestReport = entry.reported;
        return {ids: [...new Set(ids)], affects: version =>
          unreadable || alternatives.length === 0 || alternatives.some(matches => matches(version))};
      });
      index.set(distribution, advisories);
    }
    if (index.dataDate === null && newestReport) {
      const date = Date.parse(newestReport + 'T00:00:00Z');
      if (!Number.isNaN(date)) index.dataDate = date;
    }
    return index;
  }

  // A message if the list looks like it is no longer being updated, else null.  Advisories are
  // published every few days, so a list with nothing recent would silently miss new ones.
  function staleWarning(index, now = Date.now()) {
    if (index.dataDate === null) return "The CVE list has no dates, so it can't be checked for being out of date.";
    const days = Math.floor((now - index.dataDate) / 86400000);
    if (days <= staleAfterDays) return null;
    return `The CVE list may be out of date: its newest ${index.generated ? 'update' : 'advisory'} is from ${
      new Date(index.dataDate).toISOString().slice(0, 10)} (${days} days ago).`;
  }

  function findAdvisories(index, row) {
    // Advisories apply to distribution releases, not a bundled module's $VERSION.
    const filename = row.path.split('/').pop();
    const release = filename.match(/^(.+)-(v?\d[\d._]*)(?:-TRIAL)?\.(?:tar\.(?:gz|bz2|xz|zst|Z)|tgz|tbz2|zip|tar)$/i);
    if (!release) return [];
    const advisories = index.get(release[1]);
    if (!advisories) return [];
    let version;
    try { version = parseVersion(release[2]); } catch { return []; }
    return advisories.filter(advisory => advisory.affects(version));
  }

  async function download(onStatus) {
    onStatus('Downloading CVE list…');
    const response = await fetch(feedUrl, {credentials: 'omit', mode: 'cors'});
    if (!response.ok) throw new Error(`CVE download: HTTP ${response.status}`);
    const text = await response.text();
    onStatus('Reading CVE list…');
    return parseFeed(text);
  }

  return Object.freeze({feedUrl, parseVersion, compareVersions, parseFeed, findAdvisories, staleWarning, download});
})();
