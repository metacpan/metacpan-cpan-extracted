package Data::Dig::XS;

use strict;
use warnings;

our $VERSION = '0.900';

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

A three-step walk was about 5 times as fast as in pure Perl for methods, 19
times for hash keys and 25 times for array indexes, on Perl 5.44.0 and an Apple
M4. The methods were plain accessors; the more work a method does, the smaller
the gain. For methods, the walk was also faster than the guarded chain that
C<dig> replaces, C<$x && $x-E<gt>a && $x-E<gt>a-E<gt>b>. For hash keys and array
indexes, the guarded chain was still faster.

The common steps run in C: a method found on an object, a key of a plain hash
and an index of a plain array. When a walk reaches any other step, such as an
C<AUTOLOAD> method or a tied hash, Data::Dig takes the rest of the walk at its
usual speed.

=head1 CAVEATS

The XS version of C<dig> and C<dig_m> differs from the pure-Perl version in
these ways:

=over 4

=item * In a method that a step calls, C<caller> gives the package that called
C<dig> or C<dig_m>, as in a direct call. Pure Perl gives C<Data::Dig>.

=item * A stack trace from C<confess> doesn't show C<dig> or C<dig_m>. Pure Perl
shows a few calls inside Data::Dig.

=item * When a method dies, a C<$SIG{__DIE__}> handler runs once. Pure Perl runs
it twice.

=item * When a method written in C dies, its message is left as it is. Pure Perl
prefixes it with the function name and step, such as C<dig: step 2, 'name':>.

=back

When Data::Dig takes the rest of a walk, as L</DESCRIPTION> says, the walk
behaves as in pure Perl from there on. A call to a missing method is one of
those steps.

=head1 TRIVIA

Nobody needs to know any of this, but it was tested anyway.

=over 4

=item * C<caller> skips every XS function, not just these. That is why
C<caller>, and a stack trace from C<confess>, don't show C<dig> or C<dig_m>.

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
