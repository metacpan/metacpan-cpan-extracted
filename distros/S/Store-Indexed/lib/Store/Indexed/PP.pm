package Store::Indexed::PP;
# ABSTRACT: Pure-Perl backend for Store::Indexed
use strict;
use warnings;
use Carp qw(croak);

our $VERSION = '0.2';

our %CACHE;

sub new {
    my ($class, @fields) = @_;
    @fields = sort @fields;
    croak "new() braucht mindestens einen Spaltennamen" unless @fields;
    my %seen;
    for my $key (@fields) {
        croak "Ungueltiger Spaltenname" unless defined $key && $key =~ /\A\w+\z/a;
        croak "Doppelter Spaltenname '$key'" if $seen{$key}++;
    }

    my $id  = join '::', @fields;
    my $pkg = $CACHE{$class}{$id} ||= _build("${class}::I::${id}", $class, @fields);
    return bless [], $pkg;
}

# Klasse mit Accessoren fuer genau diesen Spaltensatz
sub _build {
    my ($pkg, $class, @fields) = @_;
    my $cols = @fields;
    no strict 'refs';
    @{"${pkg}::ISA"} = ($class);
    for my $col (0 .. $#fields) {
        my $key = $fields[$col];
        # flaches Array: IDs werden fortlaufend vergeben
        my $get = sub {
            croak "Aufruf: \$store->get_$key(\$id)" if @_ < 2;
            my $id = int($_[1] // 0);
            return $id < 0 ? undef : $_[0][$id * $cols + $col];
        };
        my $set = sub {
            croak "Aufruf: \$store->set_$key(\$id, \$value)" if @_ < 2;
            my $id = int($_[1] // 0);
            croak "Store: id $id ausserhalb von 0..2147483647"
                if $id < 0 || $id > 0x7FFF_FFFF;
            return $_[0][$id * $cols + $col] = $_[2];
        };
        *{"${pkg}::get_$key"}    = $get;
        *{"${pkg}::set_$key"}    = $set;
        *{"${pkg}::exists_$key"} = sub { defined $get->(@_) };
        *{"${pkg}::delete_$key"} = sub {
            croak "Aufruf: \$store->delete_$key(\$id)" if @_ < 2;
            my $id = int($_[1] // 0);
            undef $_[0][$id * $cols + $col]
                if $id >= 0 && $id * $cols + $col < @{ $_[0] };
            return;
        };
    }
    *{"${pkg}::fields"} = sub { @fields };
    return $pkg;
}

sub compact { return }    # nur fuer die XS-Variante von Bedeutung

1;

=head1 NAME

Store::Indexed::PP - Pure-Perl backend for Store::Indexed

=head1 SYNOPSIS

    use Store::Indexed::PP;

    my $store = Store::Indexed::PP->new(qw(color weight));
    $store->set_color(1, "red");
    my $color = $store->get_color(1);

=head1 DESCRIPTION

Stores the values in one flat Perl array. IDs are expected to be assigned
sequentially: all rows below the highest ID take up memory. Used by L<Store::Indexed> if the
XS backend is not available.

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
