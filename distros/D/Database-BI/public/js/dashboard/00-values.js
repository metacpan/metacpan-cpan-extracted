// What a cell's text means, with no page in it: the date shapes the page reads,
// the sortable key of a date, and how a column of cell texts sorts.  It needs
// parseAccounting (public/js/parse_accounting.js) and nothing from the page, so
// t/js-dashboard.t loads it on its own.
// The one list of date texts the page reads: YYYY-MM-DD, M/D/YYYY (or D/M/YYYY)
// and D-Mon-YYYY.  The server reads the same three (Util::to_iso_date and
// Util::date_text_key); t/date-reader.t fails if the two lists differ.  Every
// place in this script that asks "is this cell a date" calls biIsDateText.
var BI_DATE_MONTHS = { jan: 1, feb: 2, mar: 3, apr: 4, may: 5, jun: 6,
                       jul: 7, aug: 8, sep: 9, oct: 10, nov: 11, dec: 12 };
function biIsDateText(s) {
  if (/^\d{4}-\d{2}-\d{2}$/.test(s) || /^\d{1,2}\/\d{1,2}\/\d{4}$/.test(s)) return true;
  var m = s.match(/^\d{1,2}-([A-Za-z]{3})-\d{4}$/);
  return !!(m && BI_DATE_MONTHS[m[1].toLowerCase()]);
}

// Returns a YYYYMMDD integer sort key for known date formats, else null.
// Handles YYYY-MM-DD (ISO), M/D/YYYY or D/M/YYYY slash formats and D-Mon-YYYY.
// monthFirst: true = M/D/YYYY, false = D/M/YYYY.
function biDateKey(s, monthFirst) {
  var m;
  m = s.match(/^(\d{4})-(\d{2})-(\d{2})$/);
  if (m) return +m[1] * 10000 + +m[2] * 100 + +m[3];
  m = s.match(/^(\d{1,2})\/(\d{1,2})\/(\d{4})$/);
  if (m) {
    var p1 = +m[1], p2 = +m[2], yr = +m[3];
    return monthFirst ? yr * 10000 + p1 * 100 + p2
                      : yr * 10000 + p2 * 100 + p1;
  }
  m = s.match(/^(\d{1,2})-([A-Za-z]{3})-(\d{4})$/);
  if (m && BI_DATE_MONTHS[m[2].toLowerCase()]) {
    return +m[3] * 10000 + BI_DATE_MONTHS[m[2].toLowerCase()] * 100 + +m[1];
  }
  return null;
}

// biValueComparator(values, asc) -> function (a, b)
// How a column of cell texts sorts: as dates when every non-empty value is
// one, else as numbers when every one is, else as text.  The table's own sort
// and Print both use it, so a print is in the order the table shows.
function biValueComparator(values, asc) {
  var nonEmpty = values.filter(function (v) { return v !== ''; });

  // Detect date columns: every non-empty value must match a known date pattern.
  var isDate = nonEmpty.length > 0 && nonEmpty.every(function (v) {
    return biIsDateText(v);
  });
  var monthFirst = true;
  if (isDate) {
    // Auto-detect M/D/YYYY vs D/M/YYYY: scan for a value that disambiguates.
    for (var di = 0; di < nonEmpty.length; di++) {
      var dm = nonEmpty[di].match(/^(\d{1,2})\/(\d{1,2})\/\d{4}$/);
      if (!dm) continue;
      if (+dm[1] > 12) { monthFirst = false; break; }
      if (+dm[2] > 12) { monthFirst = true;  break; }
    }
  }

  var numeric = !isDate && nonEmpty.length > 0 && nonEmpty.every(function (v) {
    return !isNaN(parseAccounting(v));
  });

  return function (av, bv) {
    var cmp;
    if (isDate) {
      var ak = biDateKey(av, monthFirst), bk = biDateKey(bv, monthFirst);
      cmp = (ak === null ? -Infinity : ak) - (bk === null ? -Infinity : bk);
    } else if (numeric) {
      var an = parseAccounting(av), bn = parseAccounting(bv);
      cmp = (isNaN(an) ? -Infinity : an) - (isNaN(bn) ? -Infinity : bn);
    } else {
      cmp = av.localeCompare(bv, undefined, { numeric: true, sensitivity: 'base' });
    }
    return asc ? cmp : -cmp;
  };
}
