package Dist::Zilla::Plugin::Author::HAYOBAAN::NamingTests;
use strict;
use warnings;

# ABSTRACT: Add author tests for Perl naming conventions
our $VERSION = '0.017'; # VERSION

use Moose;
with 'Dist::Zilla::Role::FileGatherer',
    'Dist::Zilla::Role::TextTemplate',
    'Dist::Zilla::Role::PrereqSource';

use Dist::Zilla::File::InMemory;
use Data::Section 0.004 -setup;

#pod =attr package_exemptions
#pod
#pod Space-separated regular expressions of package name components the test accepts despite not starting
#pod with an uppercase letter. The policy checks each component of a package name separately, so to
#pod accept C<File::stat::Extra>, exempt C<stat>. These are added to the policy's own default (C<main>).
#pod
#pod =cut

has package_exemptions => (
  is      => 'ro',
  isa     => 'Str',
  default => '',
);

#pod =attr subroutine_exemptions
#pod
#pod Space-separated regular expressions of subroutine names the test accepts despite being mixed case,
#pod e.g. camelCase aliases kept for backward compatibility. These are added to the policy's own defaults
#pod (C<AUTOLOAD>, C<DESTROY>, the tie and Moose methods, etc.).
#pod
#pod =cut

has subroutine_exemptions => (
  is      => 'ro',
  isa     => 'Str',
  default => '',
);

sub gather_files {
  my $self = shift;

  my $template = ${ $self->section_data('xt/author/naming.t') };
  $self->add_file(Dist::Zilla::File::InMemory->new(
    name    => 'xt/author/naming.t',
    content => $self->fill_in_string(
      $template,
      {
        package_exemptions    => $self->package_exemptions,
        subroutine_exemptions => $self->subroutine_exemptions,
      }
    ),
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
    'Test::Perl::Critic'                                      => '0',
    'Perl::Critic::Policy::NamingConventions::Capitalization' => '0',
  );
}

#pod =pod
#pod
#pod =head1 USAGE
#pod
#pod Add the following to your F<dist.ini>:
#pod
#pod   [Author::HAYOBAAN::NamingTests]
#pod   ; Optional exemptions
#pod   package_exemptions    = stat
#pod   subroutine_exemptions = isFile isDir
#pod
#pod =head1 DESCRIPTION
#pod
#pod Adds the author test F<xt/author/naming.t>. It checks that names follow Perl's naming conventions,
#pod using the Perl::Critic policy L<Perl::Critic::Policy::NamingConventions::Capitalization>:
#pod
#pod =for :list
#pod * subs and variables are all lowercase (snake_case), or all uppercase;
#pod * package names start with an uppercase letter (UpperCamelCase);
#pod * constants are all uppercase.
#pod
#pod This catches mixed-case names such as C<readFile>, but not run-together lowercase names such as
#pod C<headerlinetext>. The test ignores the distribution's Perl::Critic profile, so the rules are the
#pod same in every distribution. Names that must stay as they are can be exempted with
#pod L</package_exemptions> and L</subroutine_exemptions>.
#pod
#pod =head1 SEE ALSO
#pod
#pod =for :list
#pod * The underlying test L<Test::Perl::Critic>
#pod * The policy L<Perl::Critic::Policy::NamingConventions::Capitalization>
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

Dist::Zilla::Plugin::Author::HAYOBAAN::NamingTests - Add author tests for Perl naming conventions

=head1 VERSION

version 0.017

=head1 DESCRIPTION

Adds the author test F<xt/author/naming.t>. It checks that names follow Perl's naming conventions,
using the Perl::Critic policy L<Perl::Critic::Policy::NamingConventions::Capitalization>:

=over 4

=item *

subs and variables are all lowercase (snake_case), or all uppercase;

=item *

package names start with an uppercase letter (UpperCamelCase);

=item *

constants are all uppercase.

=back

This catches mixed-case names such as C<readFile>, but not run-together lowercase names such as
C<headerlinetext>. The test ignores the distribution's Perl::Critic profile, so the rules are the
same in every distribution. Names that must stay as they are can be exempted with
L</package_exemptions> and L</subroutine_exemptions>.

=head1 USAGE

Add the following to your F<dist.ini>:

  [Author::HAYOBAAN::NamingTests]
  ; Optional exemptions
  package_exemptions    = stat
  subroutine_exemptions = isFile isDir

=head1 ATTRIBUTES

=head2 package_exemptions

Space-separated regular expressions of package name components the test accepts despite not starting
with an uppercase letter. The policy checks each component of a package name separately, so to
accept C<File::stat::Extra>, exempt C<stat>. These are added to the policy's own default (C<main>).

=head2 subroutine_exemptions

Space-separated regular expressions of subroutine names the test accepts despite being mixed case,
e.g. camelCase aliases kept for backward compatibility. These are added to the policy's own defaults
(C<AUTOLOAD>, C<DESTROY>, the tie and Moose methods, etc.).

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

The policy L<Perl::Critic::Policy::NamingConventions::Capitalization>

=back

=head1 AUTHOR

Hayo Baan (it at hayobaan.nl)

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2014–2026 by Hayo Baan.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut

__DATA__
__[ xt/author/naming.t ]__
use strict;
use warnings;
use Test::More;

eval "use Test::Perl::Critic; use Perl::Critic::Policy::NamingConventions::Capitalization";
plan skip_all => 'Test::Perl::Critic required for testing naming conventions' if $@;

# Names this distribution exempts, added to the policy's own default exemptions
my %extra_exemptions = (
    package_exemptions    => '{{ $package_exemptions }}',
    subroutine_exemptions => '{{ $subroutine_exemptions }}',
);
my %default = map { ($_->{name} => $_->{default_string} // '') }
    Perl::Critic::Policy::NamingConventions::Capitalization->supported_parameters;
my $profile = "[NamingConventions::Capitalization]\n"
    . join('', map { "$_ = $default{$_} $extra_exemptions{$_}\n" } sort keys %extra_exemptions);

# The in-memory profile keeps the distribution's own Perl::Critic settings out of this check
Test::Perl::Critic->import(
    '-profile'       => \$profile,
    '-single-policy' => 'NamingConventions::Capitalization',
);
all_critic_ok(grep { -d } qw(lib bin script));
