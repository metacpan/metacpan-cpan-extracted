// Wraps every match of the configured patterns in a clickable element that
// copies the matched value. See RT::Extension::ClickToCopy for the documentation.
(function () {
    'use strict';

    // A custom element instead of a span, as RT's stylesheets give spans a
    // margin in some places, such as search results.
    const TAG = 'rt-click-to-copy';

    // Never touch editable content, controls, or menus and pickers, where a
    // click already has to mean something else.
    const SKIP = [
        TAG,
        'script', 'style', 'noscript', 'template', 'svg', 'canvas', 'iframe',
        'textarea', 'input', 'select', 'button', '.btn',
        '[contenteditable]', '.ck', '.ts-wrapper', '.ts-dropdown',
        '.ui-autocomplete', '.dropdown-menu',
        '#main-navigation', '#page-navigation', '.jGrowl',
    ].join(',');

    // Pointer movement in pixels that makes a click a text selection instead.
    const DRAG_DISTANCE = 4;

    let regexes = [];
    let pressedAt = null;

    function compile(patterns) {
        const compiled = [];
        (patterns || []).forEach(function (pattern) {
            try {
                compiled.push(new RegExp(pattern.source, pattern.flags + 'g'));
            } catch (e) {
                console.error('ClickToCopy: skipping invalid pattern', pattern.source, e);
            }
        });
        return compiled;
    }

    // Non-overlapping [start, end] pairs; the earliest match wins, then the
    // longest one.
    function findMatches(text) {
        const found = [];
        regexes.forEach(function (regex) {
            for (const match of text.matchAll(regex)) {
                if (match[0].trim()) {
                    found.push([match.index, match.index + match[0].length]);
                }
            }
        });
        found.sort((a, b) => a[0] - b[0] || b[1] - a[1]);

        let end = 0;
        return found.filter(function (range) {
            if (range[0] < end) return false;
            end = range[1];
            return true;
        });
    }

    function wrapTextNode(node) {
        const text = node.nodeValue;
        const matches = findMatches(text);
        if (!matches.length) return;

        const fragment = document.createDocumentFragment();
        let position = 0;
        matches.forEach(function ([start, end]) {
            fragment.append(text.slice(position, start));
            const element = document.createElement(TAG);
            element.title = loc_key('click_to_copy_title');
            element.textContent = text.slice(start, end);
            fragment.append(element);
            position = end;
        });
        fragment.append(text.slice(position));
        node.replaceWith(fragment);
    }

    function scan(root) {
        const element = root.nodeType === Node.TEXT_NODE ? root.parentElement : root;
        if (!element || !element.isConnected || element.closest(SKIP)) return;

        if (root.nodeType === Node.TEXT_NODE) {
            wrapTextNode(root);
            return;
        }

        const walker = document.createTreeWalker(
            root,
            NodeFilter.SHOW_ELEMENT | NodeFilter.SHOW_TEXT,
            function (node) {
                if (node.nodeType === Node.TEXT_NODE) return NodeFilter.FILTER_ACCEPT;
                return node.matches(SKIP) ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_SKIP;
            }
        );
        // Collect first: wrapping changes the tree being walked.
        const nodes = [];
        while (walker.nextNode()) nodes.push(walker.currentNode);
        nodes.forEach(wrapTextNode);
    }

    // navigator.clipboard only exists on HTTPS (or localhost), so plain HTTP
    // installations need the older API.
    function legacyCopy(value) {
        let copied = false;
        const onCopy = function (event) {
            event.clipboardData.setData('text/plain', value);
            event.preventDefault();
            event.stopImmediatePropagation();
            copied = true;
        };
        document.addEventListener('copy', onCopy, true);
        try {
            document.execCommand('copy');
        } finally {
            document.removeEventListener('copy', onCopy, true);
        }
        return copied;
    }

    async function copy(value) {
        let copied = false;
        if (navigator.clipboard && window.isSecureContext) {
            try {
                await navigator.clipboard.writeText(value);
                copied = true;
            } catch (e) {
                // Denied by the browser; the legacy API may still work.
            }
        }
        copied = copied || legacyCopy(value);

        const message = loc_key(copied ? 'click_to_copy_copied' : 'click_to_copy_failed');
        // jGrowl renders HTML, and the value comes from ticket content.
        jQuery.jGrowl(escapeHTML(message + ' ' + value), { themeState: 'none' });
    }

    function activate(event) {
        const element = event.target instanceof Element && event.target.closest(TAG);
        if (!element) return;

        // Leave "open in new tab" and friends to the surrounding link, and
        // don't get in the way of selecting text with the mouse.
        if (event.ctrlKey || event.metaKey || event.shiftKey || event.altKey) return;
        if (pressedAt && Math.hypot(event.clientX - pressedAt.x, event.clientY - pressedAt.y) > DRAG_DISTANCE) return;

        event.preventDefault();
        event.stopImmediatePropagation();
        copy(element.textContent);
    }

    function start() {
        regexes = compile(window.RT && RT.Config && RT.Config.ClickToCopyPatterns);
        if (!regexes.length) return;

        // Capture phase, to run before htmx and RT's own click handlers.
        document.addEventListener('mousedown', function (event) {
            pressedAt = { x: event.clientX, y: event.clientY };
        }, true);
        document.addEventListener('click', activate, true);

        // RT loads most of a page (and every page after the first) through
        // htmx, so keep watching for new content.
        const observer = new MutationObserver(function (records) {
            records.forEach((record) => record.addedNodes.forEach(function (node) {
                if (node.nodeType === Node.ELEMENT_NODE || node.nodeType === Node.TEXT_NODE) {
                    scan(node);
                }
            }));
            // Forget the changes just made above.
            observer.takeRecords();
        });
        scan(document.body);
        observer.observe(document.documentElement, { childList: true, subtree: true });
    }

    if (document.readyState === 'loading') {
        document.addEventListener('DOMContentLoaded', start);
    } else {
        start();
    }
})();
