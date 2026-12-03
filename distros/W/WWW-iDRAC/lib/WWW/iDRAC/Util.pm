package WWW::iDRAC::Util;

# ABSTRACT: The small translations every part of WWW::iDRAC needs

use strict;
use warnings;
use Exporter qw( import );
use Scalar::Util qw( looks_like_number );

our $VERSION = '0.001';

our @EXPORT_OK = qw( text number health_of state_of list_of );


sub text {
  my ( $value ) = @_;
  return undef if !defined $value || ref $value;
  ( my $text = $value ) =~ s/\A\s+|\s+\z//g;
  return length $text ? $text : undef;
}


sub number {
  my ( $value ) = @_;
  return undef unless defined $value && !ref $value && looks_like_number($value);
  my $n = $value + 0;
  # NaN and Inf parse as numbers but are not useful values; "$n == $n" is
  # false for NaN, "$n - $n" is Inf for an infinite value
  return $n == $n && $n - $n == 0 ? $n : undef;
}


my %HEALTH = ( ok => 'ok', warning => 'warning', critical => 'critical' );

sub health_of {
  my ( $status ) = @_;
  my $health = ref $status eq 'HASH' ? text( $status->{Health} ) : undef;
  return defined $health ? $HEALTH{ lc $health } : undef;
}


sub state_of {
  my ( $value ) = @_;
  my $state = text($value) // return undef;
  $state =~ s/(?<=[a-z])(?=[A-Z])/_/g;
  return lc $state;
}


sub list_of {
  my ( $value ) = @_;
  return grep { ref $_ eq 'HASH' } ref $value eq 'ARRAY' ? @$value : ();
}


1;

__END__

=pod

=encoding UTF-8

=head1 NAME

WWW::iDRAC::Util - The small translations every part of WWW::iDRAC needs

=head1 VERSION

version 0.001

=head1 SYNOPSIS

    use WWW::iDRAC::Util qw( text number health_of state_of list_of );

=head1 DESCRIPTION

Pure functions that turn a value out of a Redfish document into what
WWW::iDRAC returns. None of them does I/O, none of them warns on a value
that is missing.

=head2 text

A string without the padding some firmware adds, or C<undef> for nothing, an
empty string and anything that is not a plain value.

=head2 number

A finite number, or C<undef> for anything that is not one: missing values,
references, NaN, Inf.

=head2 health_of

    my $health = health_of( $doc->{Status} );

C<ok>, C<warning> or C<critical> out of a Redfish C<Status>, or C<undef> when
the controller does not say.

=head2 state_of

A Redfish state in lower case with underscores: C<On> becomes C<on>,
C<PoweringOn> becomes C<powering_on>.

=head2 list_of

The hashes of a list, or nothing when there is no list.

=head1 SUPPORT

=head2 Issues

Please report bugs and feature requests at
L<https://github.com/Getty/p5-www-idrac/issues>.

=head1 CONTRIBUTING

Contributions are welcome! Please fork the repository and submit a pull request.

=head1 AUTHOR

Torsten Raudssus <getty@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Torsten Raudssus <torsten@raudssus.de> L<https://raudssus.de/>.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
