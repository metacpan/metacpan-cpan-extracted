#!/usr/bin/perl -w

use strict;
use warnings;
use v5.10;
use lib 'lib', '../lib'; # able to run prove in project dir and .t locally

use Test::More tests => 8;

use_ok('Data::Identifier::Interface::Known');

{
    my @list = Data::Identifier::Interface::Known->known(':all');
    is(scalar(@list), 0, 'Default empty :all list');
}

{
    my @list = eval {Data::Identifier::Interface::Known->known('XXX')};
    my $err = $@;
    is(scalar(@list), 0, 'Empty unknown list list');
    ok(!!$err, 'Unknown list is error');
}

{
    my @list = eval {Data::Identifier::Interface::Known->_known_provider(':all', nxoption => 1)};
    ok(scalar(@list) == 0 && !!$@, 'Unknown option to provider is error');
}

{
    my @list = Data::Identifier::Interface::Known->known(':all', skip_invalid => 1);
    is(scalar(@list), 0, 'Default empty :all list');
}

{
    my $cl = Data::Identifier::Interface::Known->known(':all', listas => 'Data::Identifier::Cloudlet');
    isa_ok($cl, 'Data::Identifier::Cloudlet');
    is(scalar($cl->entries), 0, 'Default empty :all list');
}

exit 0;
