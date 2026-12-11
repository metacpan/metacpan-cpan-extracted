#!/usr/bin/perl -w

use strict;
use warnings;
use v5.10;
use lib 'lib', '../lib'; # able to run prove in project dir and .t locally

use Test::More tests => 16;

use_ok('Data::Identifier');

my $identifier = Data::Identifier->new(uuid => 'c2cef883-7677-4f0a-9bec-26c6db7afbc1');
my $v;

isa_ok($identifier, 'Data::Identifier');
is($identifier->type->uuid, '8be115d2-dc2f-4a98-91e1-a6e3075cbc31', 'type uuid');
is($identifier->type->sid, 2, 'type sid');
is($identifier->type->displayname, 'uuid', 'type name');
is($identifier->uuid, 'c2cef883-7677-4f0a-9bec-26c6db7afbc1', 'uuid');
is($identifier->uri,  'urn:uuid:c2cef883-7677-4f0a-9bec-26c6db7afbc1', 'uri');
is($identifier->uri(style => 'uriid'),  'https://uriid.org/uuid/c2cef883-7677-4f0a-9bec-26c6db7afbc1', 'uri style uriid');
is($identifier->uri(default => undef, no_defaults => 1),  undef, 'uri no defaults but default');
$v = eval {$identifier->uri(no_defaults => 1)};
ok(!defined($v) && !!$@, 'uri no defaults no default');
is($identifier->oid,  '2.25.258944884788266315411817059837074406337', 'oid');
is($identifier->oid(default => undef, no_defaults => 1),  undef, 'oid no defaults but default');
$v = eval {$identifier->oid(no_defaults => 1)};
ok(!defined($v) && !!$@, 'oid no defaults no default');
is($identifier->ise,  'c2cef883-7677-4f0a-9bec-26c6db7afbc1', 'ise');
is($identifier->as('URI'),  'urn:uuid:c2cef883-7677-4f0a-9bec-26c6db7afbc1', 'as(URI)');
$v = eval {$identifier->as('Bad::Package')};
ok(!defined($v) && !!$@, 'as(Bad::Package)');

exit 0;
