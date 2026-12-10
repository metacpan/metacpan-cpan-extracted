use strict;
use warnings;

# this test was generated with Dist::Zilla::Plugin::Test::NoTabs 0.15

use Test::More 0.88;
use Test::NoTabs;

my @files = (
    'lib/XS/Logger.pm',
    't/00-compile.t',
    't/00-object.t',
    't/00-report-prereqs.dd',
    't/00-report-prereqs.t',
    't/02-log-file-path.t',
    't/borrowed-buffers.t',
    't/concurrent-writers.t',
    't/custom-path-file.t',
    't/die-message.t',
    't/dollar0-value.t',
    't/escape-single-eval.t',
    't/fork.t',
    't/format-buffer-lent.t',
    't/format-changed-during-call.t',
    't/format-percent-n.t',
    't/function-call-object.t',
    't/levels.t',
    't/lib/Test/XSLogger.pm',
    't/log-file-open.t',
    't/log-level.t',
    't/log-path-nul.t',
    't/logger-freed-during-call.t',
    't/magical-args.t',
    't/message-arg-types.t',
    't/message-control-chars.t',
    't/message-literal.t',
    't/new-class-copy.t',
    't/new-invalid-option.t',
    't/new-option-magic.t',
    't/object-file-path.t',
    't/object-lifetime.t',
    't/object-ownership.t',
    't/path-file-magic.t',
    't/setter-magic.t',
    't/thread-clone.t',
    't/unblessed-refs.t'
);

notabs_ok($_) foreach @files;
done_testing;
