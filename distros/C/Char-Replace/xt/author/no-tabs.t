use strict;
use warnings;

# this test was generated with Dist::Zilla::Plugin::Test::NoTabs 0.15

use Test::More 0.88;
use Test::NoTabs;

my @files = (
    'lib/Char/Replace.pm',
    't/00-load.t',
    't/00-report-prereqs.dd',
    't/00-report-prereqs.t',
    't/backslash-0.t',
    't/buffer-growth.t',
    't/build-map.t',
    't/callback-input.t',
    't/callback-leak.t',
    't/callback-map.t',
    't/coderef-map.t',
    't/compiled-map-fetch.t',
    't/compiled-map.t',
    't/custom-trim.t',
    't/deletion.t',
    't/edge-cases.t',
    't/export-ok.t',
    't/guard-clauses.t',
    't/input-coercion.t',
    't/iv-map.t',
    't/lib/RunChild.pm',
    't/list-elem-fetch.t',
    't/list-stack.t',
    't/magic-map-entry.t',
    't/replace-inplace-list.t',
    't/replace-inplace.t',
    't/replace-list.t',
    't/replace.t',
    't/stack-args.t',
    't/stress.t',
    't/taint-safety.t',
    't/thread-safety.t',
    't/tied-input.t',
    't/tied-map.t',
    't/tied-trim-chars.t',
    't/trim-chars-retype.t',
    't/trim-inplace.t',
    't/trim-list.t',
    't/trim.t',
    't/utf8-output.t',
    't/utf8-safety.t'
);

notabs_ok($_) foreach @files;
done_testing;
