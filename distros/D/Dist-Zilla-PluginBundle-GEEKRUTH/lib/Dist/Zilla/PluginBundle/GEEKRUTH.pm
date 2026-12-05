package Dist::Zilla::PluginBundle::GEEKRUTH;
use Modern::Perl;

our $VERSION   = '5.0100';           # VERSION
our $AUTHORITY = 'cpan:GEEKRUTH';    # AUTHORITY

# ABSTRACT: Be like GeekRuthie when you build your distributions

use Moose;
use Dist::Zilla;
with qw/
  Dist::Zilla::Role::PluginBundle::Easy
  Dist::Zilla::Role::PluginBundle::Config::Slicer
  Dist::Zilla::Role::PluginBundle::PluginRemover
  /;
use Type::Tiny;
use Types::Standard qw/ Str ArrayRef /;

sub version_range {
    my ( $from, $to ) = @_;
    return join ',', grep { not $_ % 2 } $from .. $to;
}

has badge => (
    isa     => 'ArrayRef',
    is      => 'ro',
    default => sub { [] },
);

sub configure {
    my ($self) = @_;
    my $arg = $self->payload;

    my $release_branch = $arg->{release_branch} || 'releases';
    my $dev_branch     = $arg->{dev_branch}     || 'main';
    my $upstream       = $arg->{upstream}       || 'origin';
    my $builder        = $arg->{builder}        || 'MakeMaker';
    my $help_wanted    = $arg->{help_wanted};
    my $builder_args   = {};

    if ( $builder eq 'ModuleBuild' ) {
        $builder_args->{mb_class} = $arg->{mb_class} if $arg->{mb_class};
    }
    elsif ( $builder eq 'MakeMaker' ) {
        $builder_args->{eumm_version} = $arg->{eumm_version} // '7.22';
    }
    $self->config_slice(qw(mb_class eumm_version));

    # ------------------------------------------------------------------
    # Source gathering and file selection
    # ------------------------------------------------------------------

    $self->add_plugins(
        [   'Git::GatherDir' => {
                exclude_filename => [
                    'Makefile.PL',
                    'Build.PL',
                    'META.json',
                    'META.yml',
                    'MANIFEST',
                    'cpanfile',
                ],
            },
        ],
    );
    $self->add_plugins(
        qw/
          PruneCruft
          ManifestSkip
          ExecDir
          /,
    );

    # ------------------------------------------------------------------
    # Version management
    # ------------------------------------------------------------------

    $self->add_plugins(
        'PreviousVersion::Changelog',
        [   'NextVersion::Semantic' => {
                major    => 'MAJOR, API CHANGES',
                minor    => 'MINOR, NEW FEATURES, ENHANCEMENTS',
                revision => 'REVISION, BUG FIXES, DOCUMENTATION, STATISTICS',
                format   => '%d.%02d%02d',
            }
        ],
    );

    # ------------------------------------------------------------------
    # Repository integration and contributors
    # ------------------------------------------------------------------

    $self->add_plugins(
        'Codeberg::Update',
        [   'Codeberg::Meta' => {
                remote   => $upstream,
                p3rl     => 1,
                metacpan => 0,
            },
        ],
        qw/
          Git::Contributors
          ContributorsFile
          /,
    );

    # ------------------------------------------------------------------
    # Distribution policies and documentation
    # ------------------------------------------------------------------

    $self->add_plugins(
        qw/
          License
          Covenant
          ContributorCovenant
          InstallGuide
          /,
        [   'SecurityPolicy' => {
                '-policy' => 'Individual',
            },
        ],
    );

    if ($help_wanted) {
        $self->add_plugins(
            [ 'HelpWanted' => { map { $_ => 1 } split q{ }, $help_wanted } ]
        );
    }

    # ------------------------------------------------------------------
    # Source and POD munging
    # ------------------------------------------------------------------

    $self->add_plugins(
        qw/
          OurPkgVersion
          /,
        [   Authority => {
                authority      => $arg->{authority} // 'cpan:GEEKRUTH',
                locate_comment => 1,
            },
        ],
        [   TidyAll => {
                conf_file => 'tidyall.ini',
            }
        ],
        qw/
          CopyrightYearFromGit
          CoalescePod
          PodWeaver
          ReadmeMarkdownFromPod
          /,
    );

    # ------------------------------------------------------------------
    # Changelog management
    # ------------------------------------------------------------------

    $self->add_plugins(
        [   'ChangeStats::Git' => {
                group          => 'STATISTICS',
                develop_branch => $dev_branch,
                release_branch => $release_branch,
            }
        ],
        [   NextRelease => {
                time_zone => 'America/New_York',
            }
        ],
    );

    # ------------------------------------------------------------------
    # Prerequisites and distribution metadata
    # ------------------------------------------------------------------

    $self->add_plugins(
        [   AutoPrereqs => {
                skip => 'parent',
                ( skip => $arg->{autoprereqs_skip} )
                  x !!$arg->{autoprereqs_skip}
            }
        ],
        [   'MinimumPerl' => {
                default_version => '5.028',
            }
        ],
        qw/
          Prereqs::Plugins
          MetaProvides::Package
          MetaData::BuiltWith
          /,
    );

    # ------------------------------------------------------------------
    # Generated tests
    # ------------------------------------------------------------------

    $self->add_plugins(
        qw/
          Test::Compile
          Test::CVE
          Test::EOF
          Test::EOL
          Test::Fixme
          Test::Kwalitee::Extra
          Test::MixedScripts
          Test::NoTabs
          Test::ReportPrereqs
          Test::TrailingSpace
          Test::UnusedVars
          /,
        [   'Test::Perl::Critic' => {
                critic_config => 'perlcritic.rc',
            },
        ],
        [   'Test::TidyAll' => {
                conf_file => 'tidyall.ini',
            },
        ]
    );

    # ------------------------------------------------------------------
    # Build artifacts
    # ------------------------------------------------------------------

    $self->add_plugins(
        [ $builder, $builder_args ],
        qw/
          CPANFile
          MetaYAML
          MetaJSON
          CycloneDX
          INI::Baked
          Manifest
          /,
    );

    # ------------------------------------------------------------------
    # Release validation
    # ------------------------------------------------------------------

    $self->add_plugins(
        qw/
          CheckChangesHasContent
          Git::Check
          SchwartzRatio
          RunExtraTests
          TestRelease
          ConfirmRelease
          /,
    );

    # ------------------------------------------------------------------
    # Release and repository management
    # ------------------------------------------------------------------

    $self->add_plugins(
        'Git::Commit',
        [   'Git::CommitBuild' => {
                branch               => '',
                release_branch       => $release_branch,
                multiple_inheritance => 1,
            }
        ],
        [   'Git::Tag' => {
                tag_format => 'v%v',
                branch     => $release_branch,
            }
        ],
    );

    if ( $ENV{FAKE} or $arg->{fake_release} ) {
        $self->add_plugins('FakeRelease');
    }
    else {
        $self->add_plugins(
            [   'Git::Push' => {
                    push_to => join q{ },
                    $upstream, $dev_branch, $release_branch,
                }
            ],
            'FakeRelease',
        );
    }

    return;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

Dist::Zilla::PluginBundle::GEEKRUTH - Be like GeekRuthie when you build your distributions

=head1 VERSION

version 5.0100

=head1 DESCRIPTION

This is the plugin bundle that Ruthie uses to release
her distributions. It's roughly equivalent to

    ; Source gathering and file selection

    [Git::GatherDir]
    exclude_filename = Makefile.PL
    exclude_filename = Build.PL
    exclude_filename = META.json
    exclude_filename = META.yml
    exclude_filename = MANIFEST
    exclude_filename = cpanfile

    [PruneCruft]
    [ManifestSkip]
    [ExecDir]

    ; Version management

    [PreviousVersion::Changelog]

    [NextVersion::Semantic]
    major = MAJOR, API CHANGES
    minor = MINOR, NEW FEATURES, ENHANCEMENTS
    revision = REVISION, BUG FIXES, DOCUMENTATION, STATISTICS
    format = %d.%02d%02d

    ; Repository integration and contributors

    [Codeberg::Update]

    [Codeberg::Meta]
    remote = origin
    p3rl = 1
    metacpan = 0

    [Git::Contributors]
    [ContributorsFile]

    ; Distribution policies and documentation

    [License]
    [Covenant]
    [ContributorCovenant]
    [InstallGuide]

    [SecurityPolicy]
    -policy = Individual

    ; Source and POD munging

    [OurPkgVersion]

    [Authority]
    authority = cpan:GEEKRUTH
    locate_comment = 1

    [TidyAll]
    conf_file = tidyall.ini

    [CopyrightYearFromGit]
    [CoalescePod]
    [PodWeaver]
    [ReadmeMarkdownFromPod]

    ; Changelog management

    [ChangeStats::Git]
    group = STATISTICS
    develop_branch = main
    release_branch = releases

    [NextRelease]
    time_zone = America/New_York

    ; Prerequisites and distribution metadata

    [AutoPrereqs]
    skip = parent

    [MinimumPerl]
    default_version = 5.028

    [Prereqs::Plugins]
    [MetaProvides::Package]
    [MetaData::BuiltWith]

    ; Generated tests

    [Test::Compile]
    [Test::CVE]
    [Test::EOF]
    [Test::EOL]
    [Test::Fixme]
    [Test::Kwalitee::Extra]
    [Test::MixedScripts]
    [Test::NoTabs]
    [Test::ReportPrereqs]
    [Test::TrailingSpace]
    [Test::UnusedVars]

    [Test::Perl::Critic]
    critic_config = perlcritic.rc

    [Test::TidyAll]
    conf_file = tidyall.ini

    ; Build artifacts

    [MakeMaker]
    eumm_version = 7.22

    [CPANFile]
    [MetaYAML]
    [MetaJSON]
    [CycloneDX]
    [INI::Baked]
    [Manifest]

    ; Release validation

    [CheckChangesHasContent]
    [Git::Check]
    [SchwartzRatio]
    [RunExtraTests]
    [TestRelease]
    [ConfirmRelease]

    ; Release and repository management

    [Git::Commit]

    [Git::CommitBuild]
    branch =
    release_branch = releases
    multiple_inheritance = 1

    [Git::Tag]
    tag_format = v%v
    branch = release

    [Git::Push]
    push_to = origin main release

    [FakeRelease]
    ; because I prefer to push to PAUSE manually!

=head1 ARGUMENTS

=over

=item C<autoprereqs_skip>

Passed as C<skip> to AutoPrereqs.

=item C<authority>

Passed to L<Dist::Zilla::Plugin::Authority>.

Defaults to C<cpan:GEEKRUTH>.

=item C<builder>

C<ModuleBuild> or C<MakeMaker>. Defaults to C<MakeMaker>.

=item C<mb_class>

Specifies the Module::Build subclass to use when generating
F<Build.PL>. This value is passed to the
L<Dist::Zilla::Plugin::ModuleBuild> plugin.

This option is only applicable when C<builder> is set to
C<ModuleBuild>. It is ignored when using C<MakeMaker>.

If not specified, the ModuleBuild plugin's default behavior
is used.

  [@GEEKRUTH]
  builder = ModuleBuild
  mb_class = My::Builder

=item C<eumm_version>

Specifies the minimum version of L<ExtUtils::MakeMaker>
required to configure the distribution. This value is passed
to the L<Dist::Zilla::Plugin::MakeMaker> plugin.

This option is only applicable when C<builder> is set to
C<MakeMaker>, which is the default builder for this bundle.
It is ignored when using C<ModuleBuild>.

If not specified, the MakeMaker plugin's default behavior
is used.

  [@GEEKRUTH]
  eumm_version = 7.22    ; the default

=item C<dev_branch>

Master development branch.

Defaults to C<main>.

=item C<release_branch>

Branch on which the CPAN images are committed.

Defaults to C<releases>.

=item C<remove_plugin>

Lets you drop a plugin from the bundle for this distro; see L<Dist::Zilla::Role::PluginBundle::PluginRemover>.

=item C<upstream>

The name of the upstream repo.

Defaults to C<origin>.

=back

=head1 ACKNOWLEDGEMENT

There is much shameless plagiarism here from the work of Yanick Champoux (CPAN: L<YANICK|https://metacpan.org/author/YANICK>). He never seems to complain.

=head1 AUTHOR

D Ruth Holloway <cpan@hiruthie.me>

=head1 COPYRIGHT AND LICENSE

This software is copyright (c) 2026 by D Ruth Holloway.

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=cut
