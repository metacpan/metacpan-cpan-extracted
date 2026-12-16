// The filter bar of a run list. Each selector is a type-ahead multi-select
// with removable chips, the dates are days in the viewer's zone, and a plain
// select chooses between pinned runs, runs not pinned, or both. Machine and branch each
// have a select for how their chips match: the whole value, or its start, its
// end, or any part. Changes
// collect until the viewer presses Apply, or presses Enter in a date box or an
// empty selector. That loads the newest page of the new list. The page's query
// string holds every filter.
t2hui.filter = {
    KINDS: ['user', 'project', 'machine', 'branch'],
    DATES: ['from', 'to'],
    CHOICES: { pinned: [['', 'Any'], ['yes', 'Pinned only'], ['no', 'Not pinned']] },
    MATCHES: [['exact', 'Exact'], ['prefix', 'Prefix'], ['postfix', 'Postfix'], ['partial', 'Partial']],
    MATCHED: ['machine', 'branch'],
    LABELS: { user: 'User', project: 'Project', machine: 'Machine', branch: 'Branch', from: 'From', to: 'To (inclusive)', pinned: 'Pinned' },
};

// Returns the filters in a query string, as URLSearchParams.
t2hui.filter.from_query = function(search) {
    var page = new URLSearchParams(search);
    var out  = new URLSearchParams();
    var modes = t2hui.filter.MATCHED.map(function(kind) { return kind + '_match' });
    t2hui.filter.KINDS.concat(t2hui.filter.DATES, Object.keys(t2hui.filter.CHOICES), modes).forEach(function(key) {
        page.getAll(key).forEach(function(val) { if (val !== '') { out.append(key, val) } });
    });

    // A match mode without a machine or branch to match filters nothing.
    t2hui.filter.MATCHED.forEach(function(kind) { if (!out.has(kind)) { out.delete(kind + '_match') } });

    return out;
};

// Returns the filters as the poll route takes them, with the viewer's zone for the dates.
t2hui.filter.poll_query = function(filters) {
    var query = new URLSearchParams(filters.toString());
    if (query.has('from') || query.has('to')) { query.set('tz_offset', new Date().getTimezoneOffset()) }
    return query;
};

// Returns the link to this run list with $kind's filter set to the one value,
// keeping the other filters and the page size. As in Apply, a user or project
// page for another name goes to the main list, and one for this name drops the
// filter its path already holds.
t2hui.filter.link = function(kind, value) {
    var bar   = $('div#run_filters');
    var path  = window.location.pathname;
    var query = t2hui.filter.from_query(window.location.search);
    query.delete(kind);

    if (bar.attr('data-kind') !== kind) {
        query.append(kind, value);
    }
    else if (bar.attr('data-name') !== value) {
        path = base_uri;
        query.append(kind, value);
    }

    var count = new URLSearchParams(window.location.search).get('count');
    if (count) { query.append('count', count) }

    var q = query.toString();
    return path + (q ? '?' + q : '');
};

// Fills the bar. A project or user page has its own name in that selector, and
// stays on its page while that name is the only one chosen there.
t2hui.filter.build = function(bar, filters) {
    var page_kind = bar.attr('data-kind');
    var page_name = bar.attr('data-name');

    // Applying or clearing filters keeps the page size.
    var count = new URLSearchParams(window.location.search).get('count');

    var boxes   = {};
    var dates   = {};
    var choices = {};

    var button  = $('<button type="button" class="filter_apply">Apply</button>').hide();
    var changed = false;
    var mark    = function() {
        changed = true;
        button.show();
    };

    // Text typed in a selector but not picked becomes a chip as it is, so
    // Apply never waits on a lookup.
    var apply = function() {
        if (!changed) { return }
        t2hui.filter.KINDS.forEach(function(kind) { if (boxes[kind]) { boxes[kind].settle() } });
        go();
    };

    var go = function() {
        var path  = window.location.pathname;
        var query = new URLSearchParams();

        t2hui.filter.KINDS.forEach(function(kind) {
            if (!boxes[kind]) { return }
            var values = boxes[kind].values();
            if (kind === page_kind) {
                if (values.length === 1 && values[0] === page_name) { return }
                path = base_uri;
            }
            values.forEach(function(val) { query.append(kind, val) });
            if (values.length && boxes[kind].match() !== 'exact') { query.append(kind + '_match', boxes[kind].match()) }
        });

        t2hui.filter.DATES.forEach(function(key) {
            if (dates[key].val()) { query.append(key, dates[key].val()) }
        });

        Object.keys(choices).forEach(function(key) {
            if (choices[key].val()) { query.append(key, choices[key].val()) }
        });

        if (count) { query.append('count', count) }

        var q = query.toString();
        window.location.href = path + (q ? '?' + q : '');
    };

    t2hui.filter.KINDS.forEach(function(kind) {
        if (kind === 'user' && !show_user && single_user) { return }

        var initial = filters.getAll(kind);
        if (kind === page_kind && initial.indexOf(page_name) < 0) { initial.unshift(page_name) }

        // A machine or branch box has a select for how its chips match, under its label.
        var mode = null;
        if (t2hui.filter.MATCHED.indexOf(kind) >= 0) {
            mode = $('<select class="filter_match"></select>').attr('aria-label', t2hui.filter.LABELS[kind] + ' match');
            t2hui.filter.MATCHES.forEach(function(choice) { mode.append($('<option></option>').val(choice[0]).text(choice[1])) });
            mode.val(filters.get(kind + '_match') || 'exact');
            if (!mode.val()) { mode.val('exact') }
            mode.on('change', mark);
        }

        // Not a label element: a click on it would press the first chip's remove button.
        boxes[kind] = t2hui.filter.build_box(kind, initial, mark, apply, function() { return mode ? mode.val() : 'exact' });
        var label = mode ? $('<span class="filter_label"></span>').text(t2hui.filter.LABELS[kind]).append(mode) : document.createTextNode(t2hui.filter.LABELS[kind]);
        bar.append($('<span class="filter"></span>').append(label, boxes[kind].dom));
    });

    // Phones' date pickers often cannot empty a date, so each date box has its
    // own clear button. Blur is watched too, for pickers that clear silently.
    t2hui.filter.DATES.forEach(function(key) {
        var input = $('<input type="date" class="filter_date" />').val(filters.get(key) || '');
        var clear = $('<button type="button" class="filter_clear" title="Clear this date">&times;</button>');
        var check = function() {
            clear.css('visibility', input.val() === '' ? 'hidden' : 'visible');
            if (input.val() !== (filters.get(key) || '')) { mark() }
        };

        input.on('input change blur', check);
        input.on('keydown', function(e) {
            if (e.key !== 'Enter') { return }
            check();
            apply();
        });
        clear.click(function() {
            input.val('');
            check();
        });
        clear.css('visibility', input.val() === '' ? 'hidden' : 'visible');

        dates[key] = input;
        var box = $('<span class="filter_date_box"></span>').append(input, clear);
        bar.append($('<label class="filter"></label>').text(t2hui.filter.LABELS[key]).append(box));
    });

    Object.keys(t2hui.filter.CHOICES).forEach(function(key) {
        var select = $('<select class="filter_choice"></select>');
        t2hui.filter.CHOICES[key].forEach(function(choice) { select.append($('<option></option>').val(choice[0]).text(choice[1])) });
        select.val(filters.get(key) || '');
        select.on('change', mark);

        choices[key] = select;
        bar.append($('<label class="filter"></label>').text(t2hui.filter.LABELS[key]).append(select));
    });

    // Apply and Clear filters share a cell, under the boxes' column.
    var buttons = $('<span class="filter_actions_buttons"></span>');
    button.click(apply);
    buttons.append(button);

    // One tap back to the unfiltered list. A project or user page keeps its own name, which is in its path.
    if (filters.toString() !== '') {
        var reset = window.location.pathname + (count ? '?count=' + encodeURIComponent(count) : '');
        var clear = $('<button type="button" class="filter_reset">Clear filters</button>');
        clear.click(function() { window.location.href = reset });
        buttons.append(clear);
    }
    bar.append($('<span class="filter_actions"></span>').append($('<span></span>'), buttons));
};

// Builds one selector, which shows chips for the chosen values and then a
// type-ahead input. Clicking the empty input offers values of the newest runs.
// Typing searches. Arrows and Enter pick an offer. Enter on typed text makes
// the text a chip as it is, without a lookup. apply() calls settle() to do the
// same. When match() is not 'exact', nothing is offered. Tab never picks. Backspace in
// the empty input removes the last chip, and Enter there runs apply().
// changed() runs after every pick, removal, or typed text.
t2hui.filter.build_box = function(kind, initial, changed, apply, match) {
    var dom   = $('<span class="filter_box"></span>');
    var chips = $('<span class="filter_chips"></span>');
    var input = $('<input type="text" class="filter_input" />').attr('aria-label', t2hui.filter.LABELS[kind]);
    dom.append(chips, input);

    var chosen = [];
    var chip_of = {};

    // Calls cb(null) if the request fails.
    var options = function(q, cb) {
        $.ajax(base_uri + 'filter/options/' + kind, {
            data: { q: q },
            dataType: 'json',
            success: cb,
            error: function() { cb(null) },
        });
    };

    var add = function(value, label) {
        if (chosen.indexOf(value) >= 0) { return false }
        chosen.push(value);

        var chip = $('<span class="filter_chip"></span>').attr('title', value);
        var text = $('<span></span>').text(label);
        var del  = $('<button type="button" class="filter_chip_remove" title="Remove">&times;</button>');
        del.click(function() { remove(value) });
        chip.append(text, del);
        chips.append(chip);

        chip_of[value] = { chip: chip, text: text };
        return true;
    };

    var remove = function(value) {
        var i = chosen.indexOf(value);
        if (i < 0) { return }
        chosen.splice(i, 1);
        chip_of[value].chip.remove();
        delete chip_of[value];
        changed();
    };

    initial.forEach(function(value) { add(value, value) });

    // A machine's chip shows its short name, which the URL does not carry.
    if (kind === 'machine' && match() === 'exact') {
        initial.forEach(function(value) {
            options(value, function(list) {
                (list || []).forEach(function(item) {
                    if (item.value === value && chip_of[value]) { chip_of[value].text.text(item.label) }
                });
            });
        });
    }

    var pick = function(value, label) {
        input.val('');
        if (add(value, label)) { changed() }
    };

    // Makes the typed text a chip as it is.
    var settle = function() {
        var term = input.val();
        if (term === '') { return }
        pick(term, term);
        input.autocomplete('close');
    };

    input.on('input', function() {
        if (input.val() !== '') { changed() }
    });

    // Bound before the autocomplete's own keys, so this sees Enter and Tab first.
    input.on('keydown', function(e) {
        var widget = input.autocomplete('instance');

        if (e.key === 'Tab') {
            input.autocomplete('close');
            return;
        }

        if (e.key === 'Backspace' && input.val() === '' && chosen.length) {
            remove(chosen[chosen.length - 1]);
            return;
        }

        // While the menu is open, Enter selects the offer the arrows moved to, through the autocomplete.
        if (e.key !== 'Enter' || widget.menu.active) { return }
        e.preventDefault();

        var term = input.val();
        if (term === '') {
            apply();
            return;
        }

        settle();
    });

    input.autocomplete({
        minLength: 0,
        delay: 200,
        source: function(request, response) {
            if (match() !== 'exact') {
                response([]);
                return;
            }

            options(request.term, function(list) {
                response((list || []).filter(function(item) { return chosen.indexOf(item.value) < 0 }));
            });
        },
        // Keep the typed text while the arrows move through the offers.
        focus: function() { return false },
        select: function(event, ui) {
            pick(ui.item.value, ui.item.label);
            return false;
        },
    });

    input.autocomplete('instance')._renderItem = function(ul, item) {
        return $('<li></li>').attr('title', item.value).append($('<div></div>').text(item.label)).appendTo(ul);
    };

    input.on('focus click', function() {
        if (input.val() === '' && !input.autocomplete('widget').is(':visible')) { input.autocomplete('search', '') }
    });

    return {
        dom: dom,
        settle: settle,
        values: function() { return chosen.slice() },
        match: match,
    };
};
