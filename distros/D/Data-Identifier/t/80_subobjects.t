#!/usr/bin/perl -w

use strict;
use warnings;
use v5.10;
use lib 'lib', '../lib'; # able to run prove in project dir and .t locally

use Test::More tests => 15;

use_ok('Data::Identifier::Interface::Subobjects');

my $parent = Data::Identifier::Interface::Subobjects->so_new;
isa_ok($parent, 'Data::Identifier::Interface::Subobjects');

my $so = Data::Identifier::Interface::Subobjects->so_new;
isa_ok($so, 'Data::Identifier::Interface::Subobjects');

$so->so_attach(parent => $parent);
is($so->so_get('parent'), $parent, 'Parent readback (strong)');

$so->so_attach(parent => $parent);
is($so->so_get('parent'), $parent, 'Parent readback (reset)');

eval { $so->so_attach(parent => Data::Identifier::Interface::Subobjects->so_new) };
ok($@ =~ /mismatch/i, 'Mismatch detection');
is($so->so_get('parent'), $parent, 'Parent readback (reset)');

$so->so_attach(parent => $parent, weak => 1);
is($so->so_get('parent'), $parent, 'Parent readback (weak)');

is($so->so_get('fii', default => undef), undef, 'Get undefined subobject');
my $v = eval {$so->so_get('fii') };
ok(!defined($v) && $@ =~ /no such/i, 'Get undefined subobject');

$parent = undef;
ok(!defined($so->so_get('parent', default => undef)), 'Parent readback (gone)');

ok(scalar(Data::Identifier::Interface::Subobjects->KEYS) > 1, 'KEYS');

package Bad::Package {
    sub new { bless [] }
}
my $bad = Bad::Package->new;
isa_ok($bad, 'Bad::Package');
eval {$so->so_attach(db => $bad) };
ok($@ =~ /type/i, 'Bad type');
eval {$so->so_attach(bad => $bad) };
ok($@ =~ /stray/i, 'Bad key');

exit 0;
