package Store::Indexed;
# ABSTRACT: Fast, isolated key-indexed data storage
use strict;
use warnings;

our $VERSION = '0.2';
our $BACKEND;

use Carp qw(croak);

sub import {
    my ($class, @tags) = @_;
    for my $tag (@tags) {
        croak "Unbekannter Import-Tag '$tag'" unless $tag =~ /\A:(XS|PP)\z/i;
        $BACKEND = uc $1;          # 'use' ohne Tag aendert nichts
    }
}

# new(@spalten)  oder  new(fields => \@spalten, backend => 'XS'|'PP'|'AUTO')
sub new {
    my ($class, @args) = @_;

    my ($backend, @fields);
    my %args = @args % 2 ? () : @args;
    if (ref $args{fields} eq 'ARRAY') {
        $backend = $args{backend};
        @fields  = @{ $args{fields} };
    } else {
        croak "new(backend => ...) braucht auch fields => \@spalten"
            if @args == 2 && ($args[0] // '') eq 'backend'
            && ($args[1] // '') =~ /\A(?:XS|PP|AUTO)\z/i;
        @fields = @args;
    }

    my $type = uc($backend || $BACKEND || $ENV{STORE_BACKEND} || 'AUTO');
    croak "Unbekanntes Backend '$type'" unless $type =~ /\A(?:XS|PP|AUTO)\z/;
    $type = eval { require Store::Indexed::XS; 1 } ? 'XS' : 'PP'
      if $type eq 'AUTO';

    require "Store/Indexed/$type.pm";
    return "Store::Indexed::$type"->new(@fields);
}

1;

=pod

=head1 NAME

Store::Indexed - Fast, isolated key-indexed data storage.

=head1 SYNOPSIS

    use Store::Indexed;

    # Auto-detects backend (XS preferred)
    my $user_store = Store::Indexed->new(qw(username email));
    $user_store->set_username(0, "alice");

    # Multiple schemas operate independently
    my $inventory = Store::Indexed->new(qw(sku price));
    $inventory->set_sku(42, "SKU-9988");

=head1 DESCRIPTION

B<Store::Indexed> manages data via integer IDs and column names. It utilizes an 
optimized flat-array structure to ensure high performance.

The module provides both a C-based XS backend and a Pure-Perl (PP) fallback. 
Every store instance is dynamically isolated into a unique namespace, allowing 
multiple stores with different schemas to coexist safely in the same process 
without method name collisions.

=head1 METHODS

=head2 new(@keys)

Initializes a new store instance with the specified columns.

Dynamic accessors (C<get_>, C<set_>, C<exists_>, C<delete_>) are generated automatically for each 
provided key. These methods are installed into a package per set of columns,
 generated at runtime, ensuring that the method C<get_username> for 
one store does not conflict with a method of the same name in another.

Returns the instance object.

=head2 Generated Accessors

For every key provided to C<new()>, the following methods are created:

=over 4

=item * C<get_$key($id)>: Retrieves the value at the specified row (ID).

=item * C<set_$key($id, $value)>: Assigns a value to the specified row (ID).
Storing C<undef> empties the cell.

=item * C<exists_$key($id)>: True if the cell holds a defined value.

=item * C<delete_$key($id)>: Empties the cell.

=back

=head1 CONFIGURATION

=over 4

=item * B<STORE_BACKEND>: Environment variable. Set to C<XS> or C<PP> to 
override the automatic backend detection.

=item * B<use Store::Indexed ':XS'>: Force XS backend usage via import tags.

=back

=head1 AUTHOR

Milan Chrobok <mc@radiopiloten.de>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Milan Chrobok.

This is free software; you can redistribute it and/or modify it under
the terms of either the Artistic License 1.0, or the GNU General Public
License as published by the Free Software Foundation, either version 3
of the License, or (at your option) any later version. See the files
LICENSE and COPYING.

=cut
