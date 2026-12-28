package Data::Dig::XS;

use strict;
use warnings;

our $VERSION = '0.012';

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

Data::Dig::XS - the walk of Data::Dig in XS, an optional speed-up

=head1 SYNOPSIS

    # Data::Dig uses Data::Dig::XS when it is installed
    use Data::Dig qw(dig);

    my $city = dig( $order, qw(customer address city) );

    # XS, or PP if it uses its own functions
    print Data::Dig->backend;

=head1 DESCRIPTION

Data::Dig::XS makes C<dig> and C<dig_m>, the functions of L<Data::Dig>, faster.
Install it, which needs a C compiler, and load Data::Dig as before: Data::Dig
loads this module, and there is nothing in it to call.

It takes the common steps in C: a method found on an object, a key of a plain
hash and an index of a plain array. Data::Dig takes the rest, such as an
C<AUTOLOAD> method, a class name, a tied hash or an object that overloads
C<@{}>, and throws the errors, so those walks are no faster.

Where every step is taken in C, a three-step walk was about 5 times as fast as
Data::Dig's pure-Perl version for methods, 19 times for hash keys and 25 times
for array indexes, on Perl 5.44.0 and an Apple M4. The methods were plain
accessors; the more work a method does, the smaller the gain.

For methods, that is also faster than the guarded chain,
C<$x && $x-E<gt>a && $x-E<gt>a-E<gt>b>, which calls each method again for every
step after it: the walk took about three-quarters of the time. For hash keys and
array indexes, the guarded chain is still faster, by 20 to 30 nanoseconds a walk.

=head1 CAVEATS

In a method that a step calls, C<caller> gives the package that called C<dig> or
C<dig_m>. With the pure-Perl version in Data::Dig, it gives C<Data::Dig>.

The XS version leaves the less common kinds of steps, such as an C<AUTOLOAD>
method, to Data::Dig; see L</DESCRIPTION>. When a walk reaches one, Data::Dig
takes over the rest of the walk, and C<caller> gives C<Data::Dig> from there on.

When a method dies, a C<$SIG{__DIE__}> handler runs once. With the pure-Perl
version, or once Data::Dig has taken over the walk, it runs twice, as Data::Dig
catches the error and throws it again.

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

L<Data::Dig> has the functions and their documentation. It is pure Perl, and
doesn't need this module.

=head1 SUPPORT

Report bugs at L<https://github.com/tmhall/perl-Data-Dig-XS/issues>.  Report security vulnerabilities as L<https://github.com/tmhall/perl-Data-Dig-XS/security/policy> says.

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
