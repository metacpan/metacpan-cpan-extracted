#!perl -w

# Tainting is turned on at run time by Taint::Runtime rather than by -T on
# the #! line, so that the file also runs under t/cover.t, which starts each
# test with a plain "perl".  Taint::Runtime doesn't set ${^TAINT}, so
# Test::Taint's taint_checking_ok() can't be used to check it's on.

use strict;
use warnings;

use Test::DescribeMe qw(author);
use Test::Most tests => 8;
use Test::Needs 'Test::Taint';
use Taint::Runtime qw(enable $TAINT taint_env taint_start taint_enabled);

BEGIN {
	taint_start();
	$TAINT = 1;
	taint_env();
}

Test::Taint->import();
ok(taint_enabled(), 'Taint checking is on');
tainted_ok($ENV{'PATH'}, 'The environment is tainted');

require_ok('CGI::Info');
CGI::Info->import();

$ENV{'C_DOCUMENT_ROOT'} = $ENV{'HOME'};
delete $ENV{'DOCUMENT_ROOT'};

my $i = new_ok('CGI::Info');
untainted_ok($i->tmpdir());
untainted_ok($i->script_name());
untainted_ok($i->tmpdir() . '/' . $i->script_name() . '.foo');
untainted_ok($i->script_path());
