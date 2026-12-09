#!/usr/bin/perl -w

use strict;
use warnings;
use v5.10;
use lib 'lib', '../lib'; # able to run prove in project dir and .t locally

use Test::More tests => 29;

use_ok('SIRTX::Datecode');

my $dc = SIRTX::Datecode->null;
isa_ok($dc, 'SIRTX::Datecode');

foreach my $func (qw(datecode iso8601 time is_utc is_floating is_null assert_16bit precision year month day displayname)) {
    my $cb = $dc->can($func);
    my $v = eval {$dc->$cb(stray_option => 1)};
    ok(!defined($v) && $@ =~ /stray/i, $func.'() with stray option');
}

foreach my $func (qw(eq cmp)) {
    my $cb = $dc->can($func);
    my $v = eval {$dc->$cb($dc, stray_option => 1)};
    ok(!defined($v) && $@ =~ /stray/i, $func.'(itself) with stray option');
}

{
    my $v = eval {$dc->as};
    ok(!defined($v) && $@ =~ /given/i, 'as() with no as given');
}

$dc = eval {SIRTX::Datecode->new(from => [])};
ok(!defined($dc) && $@ =~ /invalid/i, 'new() with invalid from');

$dc = eval {SIRTX::Datecode->new(datecode => -1)};
ok(!defined($dc) && $@ =~ /datecode/i, 'new() with datecode -1');

$dc = eval {SIRTX::Datecode->new(datecode => 1)};
ok(!defined($dc) && $@ =~ /datecode/i, 'new() with datecode 1');

$dc = eval {SIRTX::Datecode->new(badtype => 'x')};
ok(!defined($dc) && $@ =~ /invalid/i, 'new() with badtype');

$dc = eval {SIRTX::Datecode->new(badtype => undef)};
ok(!defined($dc) && $@ =~ /not given/i, 'new() with badtype');

$dc = eval {SIRTX::Datecode->new(undef, 'badvalue')};
ok(!defined($dc) && $@ =~ /not given/i, 'new() with badtype');

$dc = eval {SIRTX::Datecode->new(undef, undef)};
ok(!defined($dc) && $@ =~ /not given/i, 'new() with badtype');

$dc = eval {SIRTX::Datecode->new(iso8601 => '2000Z', epoch_32ksec => -1)};
ok(!defined($dc) && $@ =~ /epoch_32ksec/i, 'new() with stray option');

$dc = eval {SIRTX::Datecode->new(iso8601 => '2000Z', epoch_32ksec => 0x7FFF+1)};
ok(!defined($dc) && $@ =~ /epoch_32ksec/i, 'new() with stray option');

$dc = eval {SIRTX::Datecode->new(from => 'null', stray_option => 1)};
ok(!defined($dc) && $@ =~ /stray/i, 'new() with stray option');

$dc = eval {SIRTX::Datecode->null(stray_option => 1)};
ok(!defined($dc) && $@ =~ /stray/i, 'null() with stray option');

$dc = eval {SIRTX::Datecode->now(undef, stray_option => 1)};
ok(!defined($dc) && $@ =~ /stray/i, 'now() with stray option');

exit 0;
