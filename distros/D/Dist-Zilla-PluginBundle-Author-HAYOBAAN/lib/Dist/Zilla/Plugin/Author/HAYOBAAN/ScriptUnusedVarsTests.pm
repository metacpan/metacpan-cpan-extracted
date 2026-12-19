package Dist::Zilla::Plugin::Author::HAYOBAAN::ScriptUnusedVarsTests;
use strict;
use warnings;

# ABSTRACT: Add author tests for unused variables in scripts
our $VERSION = '0.017'; # VERSION

use Moose;
with 'Dist::Zilla::Role::FileGatherer', 'Dist::Zilla::Role::PrereqSource';

use Dist::Zilla::File::InMemory;
use Data::Section 0.004 -setup;

sub gather_files {
  my $self = shift;

  $self->add_file(Dist::Zilla::File::InMemory->new(
    name    => 'xt/author/unused-vars-scripts.t',
    content => ${ $self->section_data('xt/author/unused-vars-scripts.t') },
  ));
  return;
}

sub register_prereqs {
  my $self = shift;

  return $self->zilla->register_prereqs(
    {
      type  => 'requires',
      phase => 'develop',
    },
    'Test::Perl::Critic'                                          => '0',
    'Perl::Critic::Policy::Variables::ProhibitUnusedVarsStricter' => '0',
  );
}

#pod =pod
#pod
#pod =head1 USAGE
#pod
#pod Add the following to your F<dist.ini>:
#pod
#pod   [Author::HAYOBAAN::ScriptUnusedVarsTests]
#pod
#pod =head1 DESCRIPTION
#pod
#pod Adds the author test F<xt/author/unused-vars-scripts.t>. It checks the Perl scripts in the F<bin>
#pod and F<script> directories for unused variables, with the Perl::Critic policy
#pod L<Perl::Critic::Policy::Variables::ProhibitUnusedVarsStricter>.
#pod
#pod L<Dist::Zilla::Plugin::Test::UnusedVars> checks the modules, by inspecting their compiled code. That
#pod doesn't work for scripts, as loading a script runs it. This test checks the scripts statically
#pod instead. The policy also catches variables with an initializer and unused values unpacked from
#pod C<@_>.
#pod
#pod The test ignores the distribution's Perl::Critic profile, so the rules are the same in every
#pod distribution.
#pod
#pod =head1 SEE ALSO
#pod
#pod =for :list
#pod * The underlying test L<Test::Perl::Critic>
#pod * The policy L<Perl::Critic::Policy::Variables::ProhibitUnusedVarsStricter>
#pod
#pod =cut

#pod =for Pod::Coverage gather_files register_prereqs
#pod
#pod =cut

__PACKAGE__->meta->make_immutable;
no Moose;
1;

=pod

=encoding UTF-8

=head1 NAME

Dist::Zilla::Plugin::Author::HAYOBAAN::ScriptUnusedVarsTests - Add author tests for unused variables in scripts

=head1 VERSION

version 0.017

=head1 DESCRIPTION

Adds the author test F<xt/author/unused-vars-scripts.t>. It checks the Perl scripts in the F<bin>
and F<script> directories for unused variables, with the Perl::Critic policy
L<Perl::Critic::Policy::Variables::ProhibitUnusedVarsStricter>.

L<Dist::Zilla::Plugin::Test::UnusedVars> checks the modules, by inspecting their compiled code. That
doesn't work for scripts, as loading a script runs it. This test checks the scripts statically
instead. The policy also catches variables with an initializer and unused values unpacked from
C<@_>.

The test ignores the distribution's Perl::Critic profile, so the rules are the same in every
distribution.

=head1 USAGE

Add the following to your F<dist.ini>:

  [Author::HAYOBAAN::ScriptUnusedVarsTests]

=for Pod::Coverage gather_files register_prereqs

=head1 BUGS

Please report any bugs or feature requests on the bugtracker
L<website|https://github.com/HayoBaan/Dist-Zilla-PluginBundle-Author-HAYOBAAN/issues>.

When submitting a bug or request, please include a test-file or a
patch to an existing test-file that illustrates the bug or desired
feature.

=head1 SEE ALSO

=over 4

=item *

The underlying test L<Test::Perl::Critic>

=item *

The policy L<Perl::Critic::Policy::Variables::ProhibitUnusedVarsStricter>

=back

=head1 AUTHOR

Hayo Baan (it at hayobaan.nl)

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2014–2026 by Hayo Baan.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut

__DATA__
__[ xt/author/unused-vars-scripts.t ]__
use strict;
use warnings;
use Test::More;
use File::Find;

eval "use Test::Perl::Critic; use Perl::Critic::Policy::Variables::ProhibitUnusedVarsStricter";
plan skip_all => 'Test::Perl::Critic and Perl::Critic::Policy::Variables::ProhibitUnusedVarsStricter '
    . 'required for testing unused variables in scripts' if $@;

# The scripts: files in bin and script with a Perl shebang line
my @scripts;
find({ no_chdir => 1, wanted => sub {
    return if !-f $_;
    open my $fh, '<', $_ or die "Can't read $_: $!";
    my $first_line = <$fh> // '';
    push(@scripts, $_) if $first_line =~ /\A#!\s*(?:\S*\/env\s+)?\S*perl/;
} }, grep { -d } qw(bin script));
plan skip_all => 'No scripts found' if !@scripts;

# The empty profile keeps the distribution's own Perl::Critic settings out of this check
Test::Perl::Critic->import(
    '-profile'       => '',
    '-single-policy' => 'Variables::ProhibitUnusedVarsStricter',
);
plan tests => scalar @scripts;
critic_ok($_) for sort @scripts;
