#!/bin/env perl

use strict;
use warnings;

use Test2::Bundle::Extended;
use Test2::Plugin::NoWarnings;

use XS::Logger;

{ package Val;
    sub TIESCALAR { my ( $class, $v, $kill ) = @_; return bless [ $v, $kill ], $class }
    sub FETCH     { my $self = shift; $self->[1]->() if $self->[1]; return $self->[0] }
    sub STORE     { }
}

our $l;

foreach my $setter (qw{set_level set_quiet}) {
    # a tied value is fetched before the logger is looked up
    $l = XS::Logger->new( { path => '/dev/null', quiet => 1 } );
    tie my $v, 'Val', 1, sub { XS::Logger::DESTROY($main::l) };
    ok !eval { $l->$setter($v); 1 }, "$setter: a FETCH that destroys the logger croaks";
    like $@, qr{^not an XS::Logger object}, "$setter: the destroyed logger is not written";

    # a plain tied value still sets the field
    $l = XS::Logger->new( { path => '/dev/null', quiet => 1 } );
    tie my $w, 'Val', 1;
    ok lives { $l->$setter($w) }, "$setter: a tied value is accepted";
    my $getter = $setter eq 'set_level' ? 'get_level' : 'get_quiet';
    is $l->$getter(), 1, "$setter: the fetched value is stored";
}

ok !eval { XS::Logger->new( { path => '/dev/null' } )->set_level("high"); 1 }, 'a non-integer level croaks';
like $@, qr{^invalid level: must be interger\.}, 'with the level message';

done_testing;
