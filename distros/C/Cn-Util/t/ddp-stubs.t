#!/usr/bin/env perl
# The p() and np() stubs, and how they load DDP, checked with a stand-in for DDP
# that records what it was given and can be told to fail.  t/00-load.t checks
# them with the real one.
#
# The cases are faults that Kimi K3.1 Pro proposed and the suite of 0.0243 did
# not notice (cnutil.kimi3.1pro.check.py mutants, 2026-12-29).
require 5.010001;
use strict;
use warnings FATAL => 'all';
use Test::More;
use Capture::Tiny 'capture';

my $fail  = '';   # '' = succeed, 'before' = die before exporting anything, 'after' = die once p() is there, 'nothing' = export nothing, 'warn' = succeed, with warnings
my $calls = 0;
my $opt;
BEGIN {
	$INC{'DDP.pm'} = __FILE__;
	package DDP;
	sub import {
		$opt = $_[1];
		$calls++;
		die "import failed\n" if $fail eq 'before';
		return if $fail eq 'nothing';
		my $pkg = caller;
		no strict 'refs';
		no warnings 'redefine';
		warn "Subroutine ${pkg}::$_ redefined at DDP.pm line 1.\n" for $fail eq 'warn' ? ('p', 'np') : ();
		warn "another warning\n" if $fail eq 'warn';
		*{"${pkg}::p"} = sub (\[@$%&];%) { 'p' };   # DDP's own prototype
		die "import failed\n" if $fail eq 'after';
		*{"${pkg}::np"} = sub (\[@$%&];%) { 'np' };
	}
}
use Cn::Util;

# As `use Cn::Util` in $pkg does, but at run time.
sub stubs { Cn::Util::_install_ddp_stubs($_[0]) }

stubs('Local::Plain');
is( Local::Plain::p([]), 'p', 'the stub calls the p() that DDP installed' );
is( $opt->{array_max}, 10, 'DDP is asked to show ten elements of an array' );
is( $opt->{show_dualvar}, 'off', '...and not to mark dualvars' );

{
	no warnings 'once';
	*Local::OwnNp::np = sub { 'mine' };
}
stubs('Local::OwnNp');
is( Local::OwnNp::p([]), 'p', 'a package with its own np() gets p()' );
is( Local::OwnNp::np(), 'mine', '...and keeps its np() when DDP is loaded' );

{
	my $handler = sub { };
	local $SIG{__WARN__} = $handler;
	stubs('Local::Warn');
	Local::Warn::p([]);
	is( $SIG{__WARN__}, $handler, 'the caller\'s warning handler is put back' );
}

{
	local @INC = ();
	local $INC{'Devel/Size.pm'};
	delete $INC{'Devel/Size.pm'};
	stubs('Local::NoSize');
	is( eval { Local::NoSize::p([]) }, 'p', 'DDP loads without Devel::Size' ) or diag $@;
	is( $opt->{show_memsize}, 0, '...and is not asked for sizes' );
}

for my $how ('before', 'after') {
	my $pkg = "Local::Fail_$how";
	my $p   = "${pkg}::p";
	stubs($pkg);
	$fail  = $how;
	$calls = 0;
	no strict 'refs';
	ok( !eval { &$p([]); 1 }, "p() dies when DDP's import dies ($how it exports p)" );
	like( $@, qr/could not load DDP into $pkg: import failed/, '...saying why' );
	next if $how eq 'after';   # the p() that DDP got as far as installing has replaced the stub
	$fail = '';
	is( eval { &$p([]) }, 'p', '...and tries again at the next call' );
	is( $calls, 2, '...by importing DDP again' );
}

$fail = '';
{
	stubs('Local::Saved');
	my $stub = \&Local::Saved::p;
	Local::Saved::p([]);
	$calls = 0;
	is( &$stub([]), 'p', 'a reference to the stub taken before the first call still works after it' );
	is( $calls, 0, '...without importing DDP again' );
}
{
	stubs('Local::Undefined');
	no warnings 'once';
	undef *Local::Undefined::np;
	Local::Undefined::p([]);
	no strict 'refs';   # by name, or perl looks np() up while it compiles this
	is( &{'Local::Undefined::np'}([]), 'np', 'an np() that was removed since `use Cn::Util` gets the one of DDP' );
}
{
	# Loaded as far as require can tell; nothing in Cn::Util or here calls it.
	local $INC{'Devel/Size.pm'} = __FILE__;
	stubs('Local::Size');
	Local::Size::p([]);
	is( $opt->{show_memsize}, 1, 'DDP is asked for sizes when Devel::Size is there' );
}
{
	$fail = 'warn';
	stubs('Local::Warned');
	my (undef, $said) = capture { Local::Warned::p([]) };
	$fail = '';
	unlike( $said, qr/redefined/, 'that DDP redefines the stubs is not reported' );
	like( $said, qr/another warning/, '...and its other warnings are' );
}

# _load() itself: the error of a module that cannot be loaded is passed on, and
# the caller's $@ outlives one that can.
ok( !eval { Cn::Util::_load('Local::No::Such::Module'); 1 }, 'a module that is not installed is an error' );
like( $@, qr{Local/No/Such/Module\.pm}, '...that names it' );
ok( !eval { Cn::Util::_load('Local::No::One', 'Local::No::Two'); 1 }, 'the first of several modules that is not installed is an error' );
like( $@, qr{Local/No/One\.pm}, '...that names the first' );
{
	eval { die "the caller's\n" };
	Cn::Util::_load('Text::Tabs');
	like( $@, qr/\Athe caller's/, 'loading a module leaves $@ alone' );
}

$fail = 'nothing';
stubs('Local::Alias');
ok( !eval { Local::Alias::p([]); 1 }, 'p() dies when DDP installs no p()' );
like( $@, qr/DDP did not install Local::Alias::p/, '...saying so' );

done_testing;
