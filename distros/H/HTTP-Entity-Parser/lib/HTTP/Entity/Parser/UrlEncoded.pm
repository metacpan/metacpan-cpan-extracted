package HTTP::Entity::Parser::UrlEncoded;

use strict;
use warnings;
use WWW::Form::UrlEncoded qw/parse_urlencoded_arrayref/;
use Carp qw/croak/;

sub new {
    my ($class, $env, $opts) = @_;
    $opts ||= {};
    my %limits = (max_body_size => 256 * 1024 * 1024, max_pairs => 1000);
    for my $name (keys %limits) {
        $limits{$name} = $opts->{$name} if exists $opts->{$name};
        croak "$name must be a non-negative integer"
            unless defined $limits{$name} && $limits{$name} =~ /\A[0-9]+\z/;
    }
    bless ['', \%limits, 0], $class;
}

sub add {
    my $self = shift;
    if (defined $_[0]) {
        croak "UrlEncoded body exceeds max_body_size"
            if length($self->[0]) + length($_[0]) > $self->[1]{max_body_size};
        my $pairs = $self->[2];
        $pairs = 1 if !$pairs && length($_[0]);
        $pairs += ($_[0] =~ tr/&;//);
        croak "UrlEncoded body exceeds max_pairs" if $pairs > $self->[1]{max_pairs};
        $self->[2] = $pairs;
        $self->[0] .= $_[0];
    }
}

sub finalize {
    return (parse_urlencoded_arrayref($_[0]->[0]), []);
}


1;
__END__

=encoding utf-8

=head1 NAME

HTTP::Entity::Parser::UrlEncoded - parser for application/x-www-form-urlencoded

=head1 SYNOPSIS

    use HTTP::Entity::Parser;
    
    my $parser = HTTP::Entity::Parser->new;
    $parser->register('application/x-www-form-urlencoded','HTTP::Entity::Parser::UrlEncoded');

=head1 DESCRIPTION

This is a parser class for application/x-www-form-urlencoded.

=head1 OPTIONS

Pass these non-negative integer options through C<register> or as the third
argument to C<new($env, $opts)>:

=over 4

=item max_body_size

Maximum encoded body size in bytes. Default: 256 MiB (268435456 bytes).

=item max_pairs

Maximum number of parameter pairs. Default: 1000. Both C<&> and C<;>
separate pairs; empty pairs are counted.

=back

Zero permits only an empty body or no pairs, respectively. Exceeding a limit
throws an exception. The top-level parser also enforces its own body limit.

=head1 LICENSE

Copyright (C) Masahiro Nagano.

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.

=head1 AUTHOR

Masahiro Nagano E<lt>kazeburo@gmail.comE<gt>

Tokuhiro Matsuno E<lt>tokuhirom@gmail.comE<gt>

=cut


