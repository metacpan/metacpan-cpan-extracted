use 5.042000;
use strict;
use warnings;

use ExtUtils::MakeMaker 6.64;
use File::Find qw(find);

my $module_file = 'src/lib/Azure/SDK.pm';
my $version = _module_version($module_file);
my %pm = _module_map('src/lib');
my %provides = _module_provides('src/lib', $version);

WriteMakefile(
    NAME             => 'Azure::SDK',
    DISTNAME         => 'Azure-SDK',
    VERSION          => $version,
    ABSTRACT         => 'Perl Azure SDK core foundations',
    AUTHOR           => 'Omnideth <omnideth@gmail.com>',
    LICENSE          => 'mit',
    MIN_PERL_VERSION => '5.042000',
    CONFIGURE_REQUIRES => {
        'ExtUtils::MakeMaker' => '6.64',
    },
    PREREQ_PM => {
        'HTTP::Tiny'      => '0.090',
        'IO::Socket::SSL' => '2.095',
        'Net::SSLeay'     => '1.94',
        'Digest::SHA'     => '6.04',
        'MIME::Base64'    => '3.16',
        'JSON::PP'        => '4.18',
        'Time::HiRes'     => '1.9778',
        'Time::Local'     => '1.35',
        'Carp'            => '1.54',
        'Scalar::Util'    => '1.70',
        'URI'             => '5.32',
        'XML::LibXML'     => '2.0210',
    },
    TEST_REQUIRES => {
        'Test::More' => '1.302214',
    },
    PM => \%pm,
    test => {
        TESTS => 'tests/unit/*.t',
    },
    dist => {
        SUFFIX => 'gz',
    },
    realclean => {
        FILES => 'README',
    },
    META_MERGE => {
        dynamic_config => 0,
        'meta-spec'    => { version => 2 },
        provides       => \%provides,
        no_index       => {
            directory => [qw(apphosts commands data docs dotnet local skills tests .agents .vscode)],
            file      => [qw(Directory.Build.props Directory.Packages.props aspire.config.json nuget.config pr-comments.md)],
        },
        resources => {
            homepage   => 'https://github.com/Omnideth/perl-azure-sdk',
            license    => ['https://opensource.org/license/mit'],
            repository => {
                type => 'git',
                url  => 'https://github.com/Omnideth/perl-azure-sdk.git',
                web  => 'https://github.com/Omnideth/perl-azure-sdk',
            },
            bugtracker => {
                web    => 'https://github.com/Omnideth/perl-azure-sdk/blob/main/CONTRIBUTING.md#support-and-reports',
                mailto => 'omnideth@gmail.com',
            },
        },
    },
);

sub _module_version {
    my ($path) = @_;
    open my $fh, '<', $path or die "Cannot read $path: $!";

    while (my $line = <$fh>) {
        return $1 if $line =~ /\Aclass\s+Azure::SDK\s+([0-9._]+)\s*\{/;
        return $1 if $line =~ /\A\s*our\s+\$VERSION\s*=\s*['"]([0-9._]+)['"]\s*;/;
    }

    die "Cannot find Azure::SDK version in $path";
}

sub _module_map {
    my ($root) = @_;
    my %modules;

    find(
        {
            no_chdir => 1,
            wanted   => sub {
                return unless -f $File::Find::name;
                return unless $File::Find::name =~ /\.(?:pm|pod)\z/;

                my $source = $File::Find::name;
                $source =~ s{\\}{/}g;
                (my $target = $source) =~ s{\A\Q$root\E/}{\$(INST_LIB)/};
                $modules{$source} = $target;
            },
        },
        $root,
    );

    die "No Perl modules found under $root" unless %modules;
    return %modules;
}

sub _module_provides {
    my ($root, $dist_version) = @_;
    my %provides;

    find(
        {
            no_chdir => 1,
            wanted   => sub {
                return unless -f $File::Find::name;
                return unless $File::Find::name =~ /\.pm\z/;

                my $source = $File::Find::name;
                $source =~ s{\\}{/}g;
                (my $module = $source) =~ s{\A\Q$root\E/}{};
                $module =~ s{\.pm\z}{};
                $module =~ s{/}{::}g;

                _assert_module_declaration($source, $module);
                $provides{$module} = {
                    file    => $source,
                    version => $dist_version,
                };
            },
        },
        $root,
    );

    die "No Perl modules found for META provides under $root" unless %provides;
    return %provides;
}

sub _assert_module_declaration {
    my ($path, $module) = @_;
    open my $fh, '<', $path or die "Cannot read $path: $!";
    my $content = do { local $/; <$fh> };
    close $fh;

    $content =~ s/^__(?:END|DATA)__\b.*//ms;
    $content =~ s/^=[A-Za-z].*?^=cut\b[^\n]*\n?//msg;

    my @decls = ($content =~ /^\s*(?:class|package)\s+([A-Za-z_][A-Za-z0-9_:]*)\b/mg);
    die "Expected single declaration for $module in $path, found: @decls\n"
        unless @decls == 1 && $decls[0] eq $module;
}

package MY;

# oneliner() quotes for the make shell (sh or cmd.exe); hand-quoted -e code breaks on one of them.
sub init_dist {
    my $self = shift;
    $self->SUPER::init_dist(@_);

    $self->{TAR} = $self->oneliner(<<'PERL', [qw(-MArchive::Tar -MFile::Find -MFile::Spec)]);
my $first = shift; my $out = ($first =~ /\A-?[A-Za-z]+\z/) ? shift : $first; my @files; find({ no_chdir => 1, wanted => sub { return if -d; push @files, join q{/}, File::Spec->splitdir($File::Find::name) } }, @ARGV); Archive::Tar->create_archive($out, 0, @files) or die qq(tar failed\n)
PERL
    $self->{COMPRESS} = $self->oneliner(<<'PERL', ['-MIO::Compress::Gzip=gzip']);
my $in = shift; gzip($in => qq($in.gz), -Level => 9) or die qq(gzip failed\n)
PERL
}

sub dist_basics {
    my $self = shift;
    my $frag = $self->SUPER::dist_basics(@_);
    $frag =~ s/^manifest\s*:/manifest : README/m;
    return $frag;
}

sub postamble {
    my ($self) = @_;
    my $render_readme = $self->oneliner(<<'PERL', [qw(-MPod::Text)]);
my $p = Pod::Text->new(utf8 => 1, width => 76); my $out = q{}; $p->output_string(\$out); $p->parse_file(q{src/lib/Azure/SDK.pod}); $out =~ s/\r\n/\n/g; open my $fh, q{>:raw:encoding(UTF-8)}, q{README} or die $!; print {$fh} $out or die $!; close $fh or die $!
PERL
    return <<"MAKE_FRAG";
README : src/lib/Azure/SDK.pod
\t$render_readme

MAKE_FRAG
}