package Praxo::Contract04::JsonNumber;

use strict;
use warnings;
use overload
    '""' => sub { $_[0]->{raw} },
    '0+' => sub { $_[0]->{value} },
    fallback => 1;

our $VERSION = '0.21.0';

sub new {
    my ($class, $kind, $raw, $value) = @_;
    return bless { kind => $kind, raw => $raw, value => $value }, $class;
}

sub kind { return $_[0]->{kind} }
sub raw { return $_[0]->{raw} }
sub value { return $_[0]->{value} }

sub is_portable_int {
    my ($self, $min) = @_;
    $min = 0 unless defined $min;
    return 0 unless $self->{kind} eq 'int';
    my $raw = $self->{raw};
    $raw = '0' if $raw eq '-0';
    return 0 if $raw =~ /^-/;
    return 0 unless $raw =~ /^[0-9]+$/ && length($raw) <= 10;
    my $num = 0 + $raw;
    return $num >= $min && $num <= 2_147_483_647 ? 1 : 0;
}

1;

=head1 NAME

Praxo::Contract04::JsonNumber - Preserves JSON integer versus float token identity

=cut
