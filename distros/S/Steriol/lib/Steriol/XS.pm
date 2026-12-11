package Steriol::XS;

use v5.36;
use strict;
use warnings;

our $VERSION = '0.002';

require XSLoader;
XSLoader::load('Steriol::XS', $VERSION);

# The C code reports errors and warnings through these, so that Carp
# names the caller's line, as for the pure-Perl code.
use Carp ();
$Carp::Internal{ +__PACKAGE__ }++;
sub _croak ($m) { Carp::croak($m) }
sub _carp ($m) { Carp::carp($m) }

# Counters: (encoder hand-offs to the reference code, encoder errors,
# decoder hand-offs, decoder errors). For tests and benchmarks.
sub stats () { _stats() }
sub reset_stats () { _reset_stats(); return }
sub threads_built () { _threads_built() }

1;

__END__

=encoding utf8

=head1 NAME

Steriol::XS - the C part of Steriol's XS backend

=head1 SYNOPSIS

    use Steriol;    # picks the XS backend when it is built

    my ($enc, $enc_err, $dec, $dec_err) = Steriol::XS::stats();

=head1 DESCRIPTION

The C code behind L<Steriol::Encoder::XS> and L<Steriol::Decoder::XS>.
Nothing here is for direct use, except the counters below, which tests
and benchmarks read.

=head1 FUNCTIONS

=head2 stats

    my ($enc, $enc_errors, $dec, $dec_errors) = Steriol::XS::stats();

Counters since the process started (or since L</reset_stats>): encoder
calls handed to the pure-Perl reference code (a third-party plugin's
page), encoder calls that ended in an error, and the same for the
decoder. The C code reports its own errors, with the reference code's
messages; nothing runs twice.

=head2 reset_stats

Sets the counters to 0.

=head2 threads_built

True when the C code was built with worker threads (POSIX threads).

=head1 SEE ALSO

L<Steriol::Encoder>, L<Steriol::Decoder>.

=head1 AUTHOR

Ruud H.G. van Tol E<lt>druud@cpan.orgE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Ruud H.G. van Tol. Released under the MIT License; see
the F<LICENSE> file in this distribution.

=cut
