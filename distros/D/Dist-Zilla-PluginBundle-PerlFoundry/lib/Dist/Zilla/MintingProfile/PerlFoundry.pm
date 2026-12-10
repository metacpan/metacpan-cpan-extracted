package Dist::Zilla::MintingProfile::PerlFoundry;
use Modern::Perl;

our $VERSION   = '1.0002';           # VERSION
our $AUTHORITY = 'cpan:GEEKRUTH';    # AUTHORITY

# ABSTRACT: PerlFoundry's Dist::Zilla minting profiles

use Moose;
with q(Dist::Zilla::Role::MintingProfile::ShareDir);

no Moose;
__PACKAGE__->meta->make_immutable;

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Dist::Zilla::MintingProfile::PerlFoundry - PerlFoundry's Dist::Zilla minting profiles

=head1 VERSION

version 1.0002

=head1 AUTHOR

D Ruth Holloway <ruth@perlfoundry.org>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by D Ruth Holloway.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
