#!/usr/bin/perl -w

use v5.20;
use lib 'lib', '../lib'; # able to run prove in project dir and .t locally

use Test::More tests => 21;

use_ok('Lingua::Generic::Interface');
use_ok('Lingua::Generic::Interface::Base');
use_ok('Lingua::Generic::Interface::Element');
use_ok('Lingua::Generic::Interface::Fragment');
use_ok('Lingua::Generic::Interface::Word');

my $v;

$v = eval {Lingua::Generic::Interface::Base->ise};
ok(!defined($v) && !!$@, 'Lingua::Generic::Interface::Base->ise');

$v = eval {Lingua::Generic::Interface::Element->natural_language};
ok(!defined($v) && !!$@, 'Lingua::Generic::Interface::Element->natural_language');

$v = eval {Lingua::Generic::Interface::Fragment->words};
ok(!defined($v) && !!$@, 'Lingua::Generic::Interface::Fragment->words');

$v = eval {Lingua::Generic::Interface::Word->new(from => [])};
ok(!defined($v) && !!$@, 'new() with invalid from');

$v = eval {Lingua::Generic::Interface::Word->new(badtype => 'x')};
ok(!defined($v) && !!$@, 'new() with badtype');

$v = eval {Lingua::Generic::Interface::Word->new(badtype => undef)};
ok(!defined($v) && !!$@, 'new() with badtype');

$v = eval {Lingua::Generic::Interface::Word->new(undef, 'badvalue')};
ok(!defined($v) && !!$@, 'new() with no type');

$v = eval {Lingua::Generic::Interface::Word->new(undef, undef)};
ok(!defined($v) && !!$@, 'new() with no type nor value');

$v = eval {Lingua::Generic::Interface::Base::eq([], [])};
ok(!defined($v) && !!$@, 'Lingua::Generic::Interface::Base->eq with unblessed inputs');

$v = eval {Lingua::Generic::Interface::Base::eq(bless([]), [])};
ok(!defined($v) && !!$@, 'Lingua::Generic::Interface::Base->eq with unblessed inputs');

# stray options:
$v = eval {Lingua::Generic::Interface::Word->new(string => 'x', stray_option => 1)};
ok(!defined($v) && $@ =~ /stray/i, 'Lingua::Generic::Interface::Word->new with stray option');

$v = eval {Lingua::Generic::Interface::Word->eq(undef, stray_option => 1)};
ok(!defined($v) && $@ =~ /stray/i, 'Lingua::Generic::Interface::Word->eq with stray option');

$v = eval {Lingua::Generic::Interface::Word->cmp(undef, stray_option => 1)};
ok(!defined($v) && $@ =~ /stray/i, 'Lingua::Generic::Interface::Word->cmp with stray option');

$v = eval {Lingua::Generic::Interface::Base->eq(undef, stray_option => 1)};
ok(!defined($v) && $@ =~ /stray/i, 'Lingua::Generic::Interface::Base->eq with stray option');

$v = eval {Lingua::Generic::Interface::Base->as_string(stray_option => 1)};
ok(!defined($v) && $@ =~ /stray/i, 'Lingua::Generic::Interface::Base->as_string with stray option');

$v = eval {Lingua::Generic::Interface::Fragment->natural_language(stray_option => 1)};
ok(!defined($v) && $@ =~ /stray/i, 'Lingua::Generic::Interface::Fragment->natural_language with stray option');

exit 0;
