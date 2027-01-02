package Dist::CycloneDX;

use v5.24;
use Moo 1;

use Carp qw( croak );
use Cpanel::JSON::XS 4.09 qw( decode_json );
use Email::Address::XS;
use List::Util qw( first );
use LWP::Protocol::https;
use LWP::UserAgent;
use Module::CoreList ();
use Module::Load qw( load );
use Module::Manifest;
use PerlX::Maybe qw( maybe );
use SBOM::CycloneDX 1.09;
use SBOM::CycloneDX::Component;
use SBOM::CycloneDX::Enum::ComponentType;
use SBOM::CycloneDX::License;
use SBOM::CycloneDX::OrganizationalContact;
use SBOM::CycloneDX::Util qw(cpan_meta_to_spdx_license);
use Scalar::Util          qw( blessed );
use Types::Common         qw( Enum HashRef InstanceOf StrMatch );
use URI::PackageURL 2.26;
use URI::Template 0.24 qw( template_process_to_string );
use URI;

use version 0.77;

use experimental qw( lexical_subs signatures );

our $VERSION = 'v0.4.6';

use namespace::clean;

# ABSTRACT: Generate CycloneDX components from module metadata


has user_agent => (
    is      => 'lazy',
    isa     => InstanceOf [qw( LWP::UserAgent )],
    builder => sub($self) {
        return LWP::UserAgent->new( timeout => 10 );
    },
);

# Based on Types::Dist DistName and DistVersion
# SPDX-SnippetBegin
# SPDX-SnippetCopyrightText: 2019 by Renee Baecker
# SPDX-License-Identifier: The Artistic License 2.0 (GPL Compatible)

my $name_re    = qr{ \A ([A-Za-z][A-Za-z0-9]*) ( - [A-Za-z0-9]+ )* \z }xmns;
my $module_re  = qr{ \A ([A-Za-z][A-Za-z0-9]*) ( :: [A-Za-z0-9]+ )* \z }xmns;
my $version_re = qr{ \A v? ( [0-9]+ ( \. [0-9]+ )* ) \z }xmns;

# SPDX-SnippetEnd


has name => (
    is       => 'ro',
    isa      => StrMatch [$name_re],
    required => 1,
);


has module => (
    is       => 'lazy',
    isa      => StrMatch [$module_re],
    builder  => sub($self) {
        return $self->name =~ s/\-/::/gr;
    }
);


has version => (
    is        => 'lazy',
    isa       => StrMatch [$version_re],
    builder   => sub($self) {
        load( my $module = $self->module );
        return $module->VERSION;
    }
);


has author => (
    is        => 'ro',
    isa       => StrMatch [ qr/ \A [A-Z]+ \z/axmns ],
    predicate => 1,
);


has maturity => (
    is      => 'ro',
    isa     => Enum [qw/ released developer /],
    default => 'released',
);


has repository_url => (
    is        => 'ro',
    isa       => InstanceOf ['URI'],
    predicate => 1,
    coerce    => sub($url) {
        return $url if ref $url;
        unless ($url =~ m| \A [a-z]+ : (\/{2,3})? |anx) {
            $url = "https://" . $url;
        }
        return URI->new($url);
    },
);


has type => (
    is        => 'ro',
    isa       => Enum [ SBOM::CycloneDX::Enum::ComponentType->values ],
    predicate => 1,
);


has metadata => (
    is  => 'lazy',
    isa => HashRef,
    builder => \&_get_metadata_from_metacpan,
);

sub _get_metadata_from_metacpan($self) {

    my $name = $self->name;
    my $ver  = $self->version;

    my $core = Module::CoreList->find_version($]);
    my $module = $self->module;

    if ($core->{$module} && version->parse( $core->{$module} ) == version->parse($ver) ) {
        $name = "perl";
        $ver  = $];
    }

    my $uri = template_process_to_string(
        "https://fastapi.metacpan.org/release/_search?q=distribution:{dist}+AND+version:{version}",
        dist    => $name,
        version => $ver
    );

    my @headers = ( Accept => 'application/json', 'User-Agent' => sprintf( 'Perl-%s-%s', __PACKAGE__, $VERSION ), );

    my $data;

    my $res = $self->user_agent->get( $uri, @headers ) or return undef;
    croak "request to ${uri} failed" unless $res->is_success;

    $data = decode_json( $res->decoded_content );

    croak "${name}-${ver} not found" unless $data->{hits} && $data->{hits}{total};

    my sub _filter($hit) {

        if ($self->has_author) {
            return $hit->{author} eq $self->author;
        }

        return $hit->{authorized} && $hit->{maturity} eq $self->maturity;
    }

    my @hits = grep { _filter($_) } grep { $_->{distribution} eq $name } map { $_->{_source} } $data->{hits}{hits}->@*;

    croak "${name}-${ver} not found" unless @hits;

    croak "multiple ${name}-${ver} matched" if @hits > 1;

    $data = $hits[0];

    return $data;
}


has component => (
    is      => 'lazy',
    isa     => InstanceOf ['SBOM::CycloneDX::Component'],
    builder => \&_build_component,
    init_arg => undef,
);

sub _build_component($self) {

    my $meta = $self->metadata;

    my $purl = URI::PackageURL->new(
        type    => 'cpan',
        name    => $meta->{distribution},
        version => $meta->{version},
    );

    if ($self->has_author) {
        $purl->namespace( $meta->{author} );
    }

    my $download = $meta->{download_url};
    if ($download) {
        $download = URI->new($download);
        if ( $self->has_repository_url ) {
            $download->host( $self->repository_url->host );
            $download->scheme( $self->repository_url->scheme );
            $download->port( $self->repository_url->port );
            if ( $download->port && $download->port == $download->default_port ) {
                $download->port(undef);
            }
        }

        my ($ext) = $download =~ / \. ((?: tar \.)? \w+ ) \z /ax;
        if ($ext ne "tar.gz") {
            $purl->qualifiers->{ext} = $ext;
        }

        my $base = $download->clone;
        $base->path("/");
        if ( $base->scheme ne "https" || $base->host ne "www.cpan.org" ) {
            if ( $base->scheme eq "https" && $base->port == $base->default_port ) {
                $base = $base->host;
            }
            $purl->qualifiers->{repository_url} = $base;
        }
    }

    my $dist   = $purl->name;
    my $module = $dist eq "perl" ? $self->module : $meta->{main_module};

    my $res = $meta->{metadata}{resources};

    if ( $dist eq "perl" ) {

        $purl->version( version->parse( $purl->version )->normal );

        # Note: older versions of Perl have outdated metadata that do not always redirect.

        $res->{repository}{web} = "https://github.com/Perl/perl5";
        $res->{bugtracker}{web} = "https://github.com/Perl/perl5/issues";

        if ( $dist ne $self->name && $dist eq "perl" ) {

            my $uri = template_process_to_string("https://fastapi.metacpan.org/source/{author}/{release}/MANIFEST",
                author  => $meta->{author},
                release => $meta->{name}
            );
            my $res = $self->user_agent->get( $uri );
            if ( $res->is_success ) {
                my $manifest = Module::Manifest->new();
                $manifest->parse( manifest => [ split /\n/, $res->decoded_content ] );

                my $prefix = "\\A ( cpan | dist | ext ) \\/ " . quotemeta( $self->name ) . "\\/";
                my $re     = qr/${prefix}/ax;
                if ( my $file = first { $_ =~ $re } $manifest->files ) {
                    my ($dir) = $file =~ $re;
                    $purl->subpath( $dir . "/" . $self->name );
                }

            }

        }

    }

# Based on Dist::Zilla::Plugin::CycloneDX
# SPDX-SnippetBegin
# SPDX-SnippetCopyrightText: 2026 Leon Timmermans
# SPDX-License-Identifier: Artistic-1.0-Perl OR GPL-1.0-or-later

    my %simple_resource;

    $simple_resource{$_} = "website"          for qw( homepage );
    $simple_resource{$_} = "mailing-list"     for qw( x_mailing_list x_mailing_list );
    $simple_resource{$_} = "social"           for qw( x_mastodon x_twitter );
    $simple_resource{$_} = "documentation"    for qw( x_wiki );
    $simple_resource{$_} = "security-contact" for qw( x_security_contact );

# SPDX-SnippetEnd

    my @externs = (
        SBOM::CycloneDX::ExternalReference->new(
            type => 'distribution',
            url  => template_process_to_string(
                "https://metacpan.org/release/{author}/{release}",
                author  => $meta->{author},
                release => $meta->{name}
            )
          ),
          SBOM::CycloneDX::ExternalReference->new( type => 'documentation', url => "https://metacpan.org/pod/${module}" ),
    );

    if ($download) {
        push @externs, SBOM::CycloneDX::ExternalReference->new( type => 'source-distribution', url => "$download" );
    }

    if ( $module ne $self->module ) {
        push @externs,
          SBOM::CycloneDX::ExternalReference->new( type => 'documentation', url => "https://metacpan.org/pod/" . $self->module ),;
    }

    if ( $meta->{changes_file} ) {
        push @externs,
          SBOM::CycloneDX::ExternalReference->new( type => 'release-notes', url => "https://metacpan.org/dist/${dist}/changes" );
    }

    if ( my $repo = $res->{repository} ) {
        push @externs, SBOM::CycloneDX::ExternalReference->new( type => 'vcs', url => $repo->{web} || $repo->{url} );
    }

    if ( my $bugs = $res->{bugtracker} ) {
        push @externs, SBOM::CycloneDX::ExternalReference->new( type => 'issue-tracker', url => $bugs->{web} );
    }

    for my $key ( keys %simple_resource ) {
        if ( my $url = $res->{$key} ) {
            push @externs, SBOM::CycloneDX::ExternalReference->new( type => $simple_resource{$key}, url => $url );
        }
    }

    my $component = SBOM::CycloneDX::Component->new(
        name        => $purl->name,
        version     => $purl->version,
        description => $meta->{abstract},
        type        => $self->has_type ? $self->type : ( $dist eq "perl" ? "platform" : "library" ),
        bom_ref     => $purl =~ s| \A pkg:cpan/ ||arx,
        purl        => $purl,
        group       => 'CPAN',
        licenses    => [ map { SBOM::CycloneDX::License->new( cpan_meta_to_spdx_license($_) ) }
                         grep { $_ ne "unknown" } $meta->{license}->@* ],
        authors     => [
            map { SBOM::CycloneDX::OrganizationalContact->new( maybe name => $_->phrase, email => $_->address ) }
            map { Email::Address::XS->parse($_) }
            grep { $_ ne "unknown" }
            $meta->{metadata}{author}->@*
        ],
        external_references => [ sort { $a->type cmp $b->type } @externs ]
    );

    return $component;
}



1;

__END__

=pod

=encoding UTF-8

=for stopwords SBOM CycloneDX MetaCPAN pURL

=head1 NAME

Dist::CycloneDX - Generate CycloneDX components from module metadata

=head1 VERSION

version v0.4.6

=head1 SYNOPSIS

    my $bom = ... # SBOM::CycloneDX object

    my $cdx = Dist::CycloneDX->new(
        name    => 'Moo',
        version => '2.000000',
    );

    $bom->components->add( $cdx->component );

=head1 DESCRIPTION

This module generates a L<SBOM::CycloneDX::Component> for a Perl distribution, based on metadata downloaded from L<MetaCPAN|https://metacpan.org>.

=head1 ATTRIBUTES

=head2 user_agent

This is a L<LWP::UserAgent>.

A default one will be used, but you may override this with one that caches GET  requests.

=head2 name

This is the distribution name (without the version).

=head2 module

This is an optional module name.

By default, it will be derived from the L</name>.

It is used for loading a module to determine the currently-installed version.

If it is different from the distributions main module, then a documentation link will be added for it.

=head2 version

This is the optional module version.

When omitted, the currently installed module version will be used.

=head2 author

An optional CPAN author id.

If an author is specified, then that author will be used to identify the module.
Unauthorised and developer releases will be accepted.

This is useful for cases where another author uploaded a fix for an otherwise abandoned module, e.g.

    my $compoent = Dist::CycloneDX->new(
        name    => 'Net-IDN-Encode',
        version => '2.501',
        author  => 'ETHER',
    );

This was added in v0.2.0.

=head2 has_author

Returns true if an L</author> was specified.

=head2 maturity

This is the maturity level of the release.
It defaults to C<released>.

This is used to differentiate developer releases from the official release, when they have the same version.

This was added in v0.4.0.

=head2 repository_url

The repository_url to use as the base for the download link in the SBOM and pURL.

When unset, it uses whatever is returned by the MetaCPAN API.

This was added in v0.3.0.

=head2 has_repository_url

Returns true when L</repository_url> was specified.

=head2 type

This is the L<component type|SBOM::CycloneDX::Enum::ComponentType>.

When unset, the component type will usually default to C<library> or (for Perl itself) C<platform>.

Set this to override it.

=head2 has_type

True when L</type> is set.

=head2 metadata

This is the metadata retrieved from the MetaCPAN API.

=head2 component

This is the component generated from the L</metadata>.

=head1 SEE ALSO

L<SBOM::CycloneDX>

=head1 SOURCE

The development version is on github at L<https://github.com/robrwo/perl-Dist-CycloneDX>
and may be cloned from L<https://github.com/robrwo/perl-Dist-CycloneDX.git>

=head1 SUPPORT

Only the latest version of this module will be supported.

This module requires Perl v5.24 or later.
Future releases may only support Perl versions released in the last ten (10) years.

=head2 Reporting Bugs and Submitting Feature Requests

Please report any bugs or feature requests on the bugtracker website
L<https://github.com/robrwo/perl-Dist-CycloneDX/issues>

When submitting a bug or request, please include a test-file or a
patch to an existing test-file that illustrates the bug or desired
feature.

If the bug you are reporting has security implications which make it inappropriate to send to a public issue tracker,
then see F<SECURITY.md> for instructions how to report security vulnerabilities.

=head1 AUTHOR

Robert Rothenberg <perl@rhizomnic.com>

=head1 CONTRIBUTOR

=for stopwords Leon Timmermans

Leon Timmermans <fawaka@gmail.com>

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2026-2027 by Robert Rothenberg.

This is free software, licensed under:

  The Artistic License 2.0 (GPL Compatible)

=cut
