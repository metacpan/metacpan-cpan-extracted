package Hash::Util::Merge;

use v5.14;
use warnings;

use Exporter 5.57 ();
use List::Util 1.45 ();
use Sub::Util 1.45 ();

our $VERSION = 'v0.4.1';

# ABSTRACT: utility functions for merging hashes


our @EXPORT_OK = qw/ mergemap /;

sub import {

    # This borrows a technique from List::Util that exports symbols $a
    # and $b to the callers namespace, so that function arguments can
    # simply use $a and $b, akin to how function arguments for sort
    # works.

    my $pkg = caller;
    no strict 'refs'; ## no critic (ProhibitNoStrict)
    ${"${pkg}::a"} = ${"${pkg}::a"};
    ${"${pkg}::b"} = ${"${pkg}::b"};
    goto &Exporter::import;
}


sub mergemap {
    my ( $fn, @hs ) = @_;  # copy the arguments; don't keep using @_

    my %r;

    my $pkg = caller;

    my @ks = List::Util::uniqstr( map { keys %$_ } @hs );
    for my $k (@ks) {

        # This now largely follows the internals of List::Util::PP::reduce.

        my ($a, @bs) = map { exists $_->{$k} ? $_->{$k} : undef } @hs;

        no strict 'refs'; ## no critic (ProhibitNoStrict)
        local *{"${pkg}::a"} = \$a;
        my $glob_b = \*{"${pkg}::b"};

        for my $b (@bs) {
            local *$glob_b = \$b;
            $a = $fn->();
        }

        $r{$k} = $a;
    }

    return \%r;
}

BEGIN {
    Sub::Util::set_prototype '&@' => \&mergemap;
}


1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Hash::Util::Merge - utility functions for merging hashes

=head1 VERSION

version v0.4.1

=for stopwords Anwar mergemap

=head1 SYNOPSIS

  use Hash::Util::Merge qw/ mergemap /;

  my %a = ( x => 1, y => 2 );
  my %b = ( x => 3, y => 7 );

  my $c = mergemap { $a + $b } \%a, \%b;

  # %c = ( x => 4, y => 9 );

=head1 DESCRIPTION

This module provides some syntactic sugar for merging simple
hashes with a function.

=head1 EXPORTS

None by default.

=head2 mergemap

  $hashref = mergemap { fn($a,$b) } \%a, \%b, \%c ...;

This returns a hash reference whose values are the result of repeatedly applying
a function to the values from all hashes, for each key.

The variables C<$a> and C<$b> refer to the value from the accumulator
(initialised to the first hash in the list) and the remaining hashes.

For example,

  my %a = ( x => 5, y => 6 );
  my %b = ( x => 2, y => 1 );

  my $c = mergemap { $a - $b } \%a, \%b;

Returns the hash reference

  ( x => 3, y => 5 );

If the hashes do not have the same set of keys, then C<$a> or C<$b>
will be C<undef> if the key is missing. (There is no means of
differentiating between a key that exists vs an C<undef> value.)

=head1 SEE ALSO

L<Hash::Merge>

=head1 SUPPORT

Only the latest version of this module will be supported.

This module requires Perl v5.14 or later.

Future releases may only support Perl versions released in the last ten years.

=head2 Reporting Bugs and Submitting Feature Requests

Please report any bugs or feature requests on the bugtracker website
L<https://github.com/robrwo/Hash-Util-Merge/issues>

When submitting a bug or request, please include a test-file or a
patch to an existing test-file that illustrates the bug or desired
feature.

If the bug you are reporting has security implications which make it inappropriate to send to a public issue tracker,
then see F<SECURITY.md> for instructions how to report security vulnerabilities.

=head1 SOURCE

The development version is on github at L<https://github.com/robrwo/Hash-Util-Merge>
and may be cloned from L<https://github.com/robrwo/Hash-Util-Merge.git>

=head1 AUTHOR

Robert Rothenberg <perl@rhizomnic.com>

This module uses code from L<List::Util::PP>.

This module was developed from work for Science Photo Library
L<https://www.sciencephoto.com>.

=head1 CONTRIBUTOR

=for stopwords Mohammad S Anwar

Mohammad S Anwar <mohammad.anwar@yahoo.com>

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2020-2026 by Robert Rothenberg.

This is free software, licensed under:

  The Artistic License 2.0 (GPL Compatible)

=cut
