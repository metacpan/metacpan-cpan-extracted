package Dist::Zilla::Plugin::MaintainerPledge;
use Modern::Perl '2019';    # v5.28
use Carp;

# ABSTRACT: add the maintainer's pledge to the distribution
our $VERSION   = '0.0002';           # VERSION
our $AUTHORITY = 'cpan:GEEKRUTH';    # AUTHORITY

use Moose;
use Dist::Zilla::File::InMemory;

with qw/
  Dist::Zilla::Role::Plugin
  Dist::Zilla::Role::FileGatherer
  Dist::Zilla::Role::TextTemplate
  Dist::Zilla::Role::MetaProvider
  /;

use experimental qw/signatures/;

has maintainer => (
    is       => 'ro',
    isa      => 'Str',
    required => 1,
);

has pledge_file => (
    is      => 'ro',
    isa     => 'Str',
    default => 'MAINTAINER_PLEDGE',
);

sub metadata {
    return { 'x_maintainer_pledge' => { 'version' => 1 } };
}

has '+zilla' => (
    handles => {
        distribution_name => 'name',
    }
);

has pledge => (
    is      => 'ro',
    lazy    => 1,
    default => sub($self) {
        $self->fill_in_string(
            pledge_template(),
            {   distribution => $self->distribution_name,
                maintainer   => $self->maintainer,
            }
        );
    },
);

sub gather_files ($self) {
    $self->add_file(
        Dist::Zilla::File::InMemory->new(
            {   content => $self->pledge,
                name    => $self->pledge_file,
            }
        )
    );
    return;
}

sub pledge_template {
    return <<'END_PLEDGE';
# CPAN Maintainer Pledge for {{ $distribution }}

I, {{ $maintainer }}, recognize that, as a maintainer of
{{ $distribution }}, I have undertaken a responsibility to its
original authors, its contributors, its users, and the wider
Perl community.

## Stewardship

In accepting this responsibility, I pledge to make reasonable
efforts to:

1. **Preserve attribution.** Respect the work of the original
   authors and subsequent contributors, preserving appropriate
   authorship, copyright notices, licensing terms, and
   acknowledgments.

2. **Maintain backward compatibility.** Preserve existing public
   interfaces and documented behavior for as long as reasonably
   possible. Where breaking changes become necessary, provide
   appropriate notice, documentation, and migration guidance.

3. **Support the Perl ecosystem.** Maintain compatibility with
   existing Perl versions wherever practical, avoiding unnecessary
   increases in minimum version requirements and unnecessary
   dependencies.

4. **Maintain quality.** Preserve and improve the distribution's
   tests, documentation, reliability, and security, recognizing
   that other software may depend upon it.

5. **Practice transparency.** Document significant changes,
   communicate maintenance decisions, and make reasonable efforts
   to respond to bug reports, security disclosures, and
   contributions.

6. **Respect the project's identity.** Recognize that maintainership
   is stewardship, not authorship. Avoid unnecessarily changing
   the distribution's purpose, scope, or character.

7. **Welcome collaboration.** Treat contributors and users with
   respect, consider worthwhile contributions fairly, and encourage
   shared responsibility for the distribution's continued health.

8. **Provide for succession.** Should I become unable or unwilling
   to continue maintaining the distribution, make reasonable
   efforts to facilitate an orderly transfer of maintenance to a
   willing and capable successor.

## Continuity of Maintenance

Recognizing that the continued availability and maintenance of
this distribution benefit the Perl community, I hereby give
modules@perl.org my consent to grant co-maintainership of the
modules within {{ $distribution }}, insofar as my own PAUSE
permissions are concerned, if all the following conditions are met:

1. I have not released the distribution for a year or more.
2. There are outstanding issues in the distribution's public
   bug tracker.
3. Email to my CPAN email address has remained unanswered for
   at least one month.
4. The requester intends to make worthwhile changes that will
   benefit CPAN and its users.

In the event of my death, the time limits in conditions (1)
and (3) do not apply.

## Scope of This Pledge

This pledge represents my personal commitment as a maintainer.
It does not impose obligations upon, or imply consent on behalf
of, any other author, contributor, or maintainer.

It is a statement of intent and good faith, not a warranty,
a guarantee of continued support, or a commitment to any
particular level of service.

I recognize that my time as a maintainer may be finite, but
the usefulness of the software need not be.

END_PLEDGE
}

__PACKAGE__->meta->make_immutable;

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Dist::Zilla::Plugin::MaintainerPledge - add the maintainer's pledge to the distribution

=head1 VERSION

version 0.0002

=head1 SYNOPSIS

In dist.ini:

    [MaintainerPledge]
    version = 1
    pledge_file = MAINTAINER_PLEDGE
    maintainer = D Ruth Holloway <cpan@hiruthie.me>

=head1 DESCRIPTION

C<Dist::Zilla::Plugin::MaintainerPledge> adds the file
'I<MAINTAINER_PLEDGE>' to the distribution. The pledgee is defined by
the C<maintainer> in the C<dist.ini> stanza.

The I<META> file of the distribution is also modified to
include a I<x_maintainer_pledge> stanza.

This Pledge is intended for those who have taken over a module after the
death or unavailability of the original author(s).

=head1 CONFIGURATION OPTIONS

=head2 version

Version of the pledge to use.

Defaults to '1' (the only version currently existing).

=head2 pledge_file

Name of the file holding the pledge.

Defaults to 'MAINTAINER_PLEDGE'.

=head2 maintainer

This parameter is B<required>, and specifies the identity of the person taking
the pledge.

=head1 ACKNOWLEDGEMENTS

With out L<YANICK|https://metacpan.org/author/YANICK>, this module wouldn't exist. He forged a path for others to follow,
by creating L<Dist::Zilla::Plugin::Covenant>.

=head1 SEE ALSO

=over

=item * L<Dist::Zilla::Plugin::Covenant>

=back

=head1 AUTHOR

D Ruth Holloway <cpan@hiruthie.me>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by D Ruth Holloway.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
