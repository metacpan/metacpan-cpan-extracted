package Dist::CycloneDX;

use v5.24;
use Moo;

use Email::Address::XS;
use LWP::UserAgent;
use Module::Load qw( load );
use JSON::MaybeXS qw( decode_json );
use SBOM::CycloneDX::Component;
use SBOM::CycloneDX::License;
use SBOM::CycloneDX::OrganizationalContact;
use SBOM::CycloneDX::Util qw(cpan_meta_to_spdx_license);
use Scalar::Util          qw( blessed );
use Types::Common         qw( HashRef InstanceOf StrMatch );
use URI::PackageURL;
use URI::Template;

use experimental qw( signatures );

our $VERSION = 'v0.1.1';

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

my $name_re    = qr{ ([A-Za-z][A-Za-z0-9]*) ( - [A-Za-z0-9]+ )* }xmns;
my $module_re  = qr{ ([A-Za-z][A-Za-z0-9]*) ( :: [A-Za-z0-9]+ )* }xmns;
my $version_re = qr{ v? ( [0-9]+ ( \. [0-9]+ )* ) }xmns;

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


has metadata => (
    is  => 'lazy',
    isa => HashRef,
    builder => \&_get_metadata_from_metacpan,
);

sub _get_metadata_from_metacpan($self) {

    my $tmpl = URI::Template->new( "https://fastapi.metacpan.org/release/_search?q=distribution:{dist}+AND+version:{version}" );

    my $uri = $tmpl->process( dist => $self->name, version => $self->version );

    my @headers = ( Accept => 'application/json', 'User-Agent' => sprintf( 'Perl-%s-%s', __PACKAGE__, $VERSION ), );

    my $data;

    my $res = $self->user_agent->get( $uri, @headers ) or return undef;
    return undef unless $res->is_success;

    $data = decode_json( $res->decoded_content );

    $data = $data->{hits}{hits}[0]->{_source};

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

    my $dist   = $purl->name;
    my $module = $meta->{main_module};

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

# SPDX-SnippetBegin

    my @externs = (
        SBOM::CycloneDX::ExternalReference->new( type => 'distribution',        url => "https://metacpan.org/dist/${dist}" ),
        SBOM::CycloneDX::ExternalReference->new( type => 'documentation',       url => "https://metacpan.org/pod/${module}" ),
        SBOM::CycloneDX::ExternalReference->new( type => 'source-distribution', url => $meta->{download_url} ),
    );

    if ( $module ne $self->module ) {
        push @externs,
          SBOM::CycloneDX::ExternalReference->new( type => 'documentation', url => "https://metacpan.org/pod/" . $self->module ),;
    }

    if ( $meta->{changes_file} ) {
        push @externs,
          SBOM::CycloneDX::ExternalReference->new( type => 'release-notes', url => "https://metacpan.org/dist/${dist}/changes" );
    }

    my $res = $meta->{metadata}{resources};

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
        type        => 'library',
        bom_ref     => join( '@', $purl->name, $purl->version ),
        purl        => $purl,
        group       => 'CPAN',
        licenses    => [ map { SBOM::CycloneDX::License->new( cpan_meta_to_spdx_license($_) ) } $meta->{license}->@* ],
        authors     => [
            map { SBOM::CycloneDX::OrganizationalContact->new( name => $_->phrase, email => $_->address ) }
            map { Email::Address::XS->parse($_) } $meta->{metadata}{author}->@*
        ],
        external_references => [ sort { $a->type cmp $b->type } @externs ]
    );

    return $component;
}



1;

__END__

=pod

=encoding UTF-8

=for stopwords SBOM CycloneDX MetaCPAN

=head1 NAME

Dist::CycloneDX - Generate CycloneDX components from module metadata

=head1 VERSION

version v0.1.1

=head1 SYNOPSIS

    my $bom = ... # SBOM::CycloneDX object

    my $compoent = Dist::CycloneDX->new(
        name    => 'Moo',
        version => '2.000000',
    );

    $bom->components->add($component);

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

This software is Copyright (c) 2026 by Robert Rothenberg.

This is free software, licensed under:

  The Artistic License 2.0 (GPL Compatible)

=cut
