package Store::Indexed::XS;
# ABSTRACT: XS backend for Store::Indexed
use strict;
use warnings;
use Carp qw(croak);

our $VERSION = '0.2';

require XSLoader;
XSLoader::load(__PACKAGE__, $VERSION);

my %package_for;

sub new {
    my ($class, @fields) = @_;
    @fields = sort @fields;              # wie PP
    croak "new() braucht mindestens einen Spaltennamen" unless @fields;
    my %seen;
    for my $key (@fields) {
        croak "Ungueltiger Spaltenname" unless defined $key && $key =~ /\A\w+\z/a;
        croak "Doppelter Spaltenname '$key'" if $seen{$key}++;
    }
    my $id   = join '::', @fields;
    my $self = _new(scalar @fields);
    my $pkg  = $package_for{$class}{$id} ||= do {
        my $name = "${class}::I::${id}";
        {
            no strict 'refs';
            @{"${name}::ISA"} = ($class);
            *{"${name}::fields"} = sub { @fields };
        }
        _install($name, $fields[$_], $_) for 0 .. $#fields;
        $name;
    };
    return bless $self, $pkg;
}

1;

=head1 NAME

Store::Indexed::XS - XS backend for Store::Indexed

=head1 SYNOPSIS

    use Store::Indexed::XS;

    my $store = Store::Indexed::XS->new(qw(color weight));
    $store->set_color(1, "red");
    my $color = $store->get_color(1);

=head1 DESCRIPTION

Stores the values in compact C memory. In addition to the common accessors
it provides C<compact()> and C<memory_bytes()>.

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
