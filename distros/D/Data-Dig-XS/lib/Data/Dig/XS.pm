package Data::Dig::XS;

use strict;
use warnings;

our $VERSION = '0.013';

use XSLoader ();

XSLoader::load( 'Data::Dig::XS', $VERSION );

# Of the call to Data::Dig::_dig_generic in XS.xs. Data::Dig uses this module
# only if its own number is the same
sub handover_version {
    return 1;
}

1;

__END__

=head1 NAME

Data::Dig::XS - make Data::Dig several times faster, with XS

=head1 SYNOPSIS

    # Load Data::Dig as before: it uses Data::Dig::XS when that is installed
    use Data::Dig qw(dig);

    my $city = dig( $order, qw(customer address city) );

    # Check that it is in use
    print Data::Dig->backend;    # XS

=head1 DESCRIPTION

Data::Dig::XS makes C<dig> and C<dig_m>, the functions of L<Data::Dig>, faster.
Data::Dig loads it automatically if it is available. Installing it needs a C
compiler.

The common steps run in C: a method found on an object, a key of a plain hash
and an index of a plain array. When a walk reaches any other step, such as an
C<AUTOLOAD> method, a tied hash or a key stored as UTF-8, Data::Dig takes the
rest of the walk at its usual speed.

A three-step walk that runs entirely in C was about 5 times as fast as in pure
Perl for methods, 19 times for hash keys and 25 times for array indexes, on Perl
5.44.0 and an Apple M4. The methods were plain accessors; the more work a method
does, the smaller the gain.

For methods, the walk took about three-quarters of the time of the guarded chain,
C<$x && $x-E<gt>a && $x-E<gt>a-E<gt>b && $x-E<gt>a-E<gt>b-E<gt>c>, which calls
each method again for every step after it. For hash keys, it took about 1.4 times
as long as the guarded chain, and for array indexes, about 1.5 times.

=head1 CAVEATS

C<caller> skips XS functions. In a method called by the XS version of C<dig> or
C<dig_m>, it gives the package that called C<dig> or C<dig_m>, as in a direct
call. In a method called by the pure-Perl version, it gives C<Data::Dig>. That
includes the steps that the XS version leaves to Data::Dig; see
L</DESCRIPTION>.

Similarly, a stack trace from C<confess> doesn't show the XS version of C<dig>
or C<dig_m>. It does show the pure-Perl version, as a few calls inside
Data::Dig.

The XS version calls methods without an C<eval>, so when a method dies, a
C<$SIG{__DIE__}> handler runs only once. However, the pure-Perl version traps
all errors with an C<eval> and rethrows them, so the handler runs twice. That
includes the steps that the XS version leaves to Data::Dig, such as a call to an
C<AUTOLOAD> method or a missing one.

When a method written in C dies, the pure-Perl version prefixes its message with
the function name and step, such as C<dig: step 2, 'name':>, as both versions do
when a step itself fails. The XS version leaves the message as it is.

=head1 TRIVIA

Nobody needs to know any of this, but it was tested anyway.

=over 4

=item * A method that calls itself through C<dig> crashes Perl at a recursion
depth of about 8,000, with a stack of 8 MB. The pure-Perl version was still
going at 100,000. Perl starts warning about deep recursion at 100.

=item * A method can improperly use C<last LABEL> to leave a loop in the code
that called C<dig>. The pure-Perl version lets it, with a handful of "Exiting"
warnings. The XS version dies with C<Label not found>, which is more than fair.

=back

=head1 SEE ALSO

L<Data::Dig> documents C<dig> and C<dig_m>. To use its pure-Perl version with
this module installed, see L<Data::Dig/ENVIRONMENT>.

=head1 SUPPORT

Report bugs at L<https://github.com/tmhall/perl-Data-Dig-XS/issues>. Report
security vulnerabilities as
L<https://github.com/tmhall/perl-Data-Dig-XS/security/policy> says.

=head1 SOURCE

L<https://github.com/tmhall/perl-Data-Dig-XS>

=head1 AUTHOR

Miller Hall E<lt>tmhall@cpan.orgE<gt>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by Miller Hall E<lt>tmhall@cpan.orgE<gt>.

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

See L<https://dev.perl.org/licenses/>

=cut
