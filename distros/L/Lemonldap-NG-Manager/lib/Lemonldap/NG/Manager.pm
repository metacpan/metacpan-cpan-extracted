# Manager main component
#
# This package contains these parts:
#  - Properties and private methods
#  - Initialization method (launched by Lemonldap::NG::Common::PSGI)
#    that declares routes
#  - Upload methods (launched by Lemonldap::NG::Common::PSGI::Router)
#
# It inherits from Conf.pm to responds to display methods and from
# Sessions.pm to manage sessions
package Lemonldap::NG::Manager;

use strict;
use utf8;
use Mouse;
use JSON;
use Plack::Util;
use Lemonldap::NG::Common::Conf::Constants;
use Lemonldap::NG::Common::PSGI::Constants;

our $VERSION = '2.24.0';

extends qw(
  Lemonldap::NG::Handler::PSGI::Router
  Lemonldap::NG::Common::Conf::AccessLib
);

has csp            => ( is => 'rw' );
has betaCsp        => ( is => 'rw' );
has cacheTag       => ( is => 'rw' );
has loadedPlugins  => ( is => 'rw', default => sub { [] } );
has hLoadedPlugins => ( is => 'rw', default => sub { {} } );

# Name of the cookie used to opt-in the new (beta) manager interface
use constant BETAUICOOKIE => 'llngmanagerbeta';

## @method boolean init($args)
# Launch initialization method
#
# @param $args hashref to merge with object
# @return 0 in case of error, 1 else
sub init {
    my ( $self, $args ) = @_;
    $args ||= {};

    if ( my $localconf = $self->confAcc->getLocalConf(MANAGERSECTION) ) {
        foreach ( keys %$localconf ) {
            $args->{$_} //= $localconf->{$_};
            $self->{$_} = $args->{$_} unless (/^(?:l|userL)ogger$/);
        }
    }

    # Manager needs to keep new Ajax behaviour
    $args->{noAjaxHook} = 0;

    return 0
      unless ( $self->Lemonldap::NG::Handler::PSGI::Router::init($args) );

    # TODO: manage errors
    unless ( -r $self->{templateDir} ) {
        $self->error("Unable to read $self->{templateDir}");
        return 0;
    }

    my $conf = $self->confAcc->getConf;
    $conf->{$_} = $args->{$_} foreach ( keys %$args );

    $self->{enabledModules} ||= "conf, sessions, notifications, 2ndFA";
    my @links;
    my @enabledModules =
      map {
        my @res = ( "Lemonldap::NG::Manager::" . ucfirst($_) );
        if ( my $tmp = $self->loadPlugin( @res, $conf ) ) {
            $self->logger->debug("Plugin $_ loaded");
            push @links,                    $_;
            push @{ $self->loadedPlugins }, $tmp;
            $self->hLoadedPlugins->{$_} = $tmp;
        }
        else {
            $self->logger->error("Unable to load $_, skipping");
            @res = ();
        }
        (@res);
      }
      split( /[,\s]+/, $self->{enabledModules} );
    unless (@enabledModules) {
        $self->logger->error('No plugins loaded, aborting');
        return 0;
    }
    unless ($conf) {
        require Lemonldap::NG::Manager::Conf::Zero;
        $conf = Lemonldap::NG::Manager::Conf::Zero::zeroConf();
    }

    # TODO: -> loadPlugin
    #for ( my $i = 0 ; $i < @enabledModules ; $i++ ) {
    #    my $mod = $enabledModules[$i];
    #    no strict 'refs';
    #    if ( &{"${mod}::addRoutes"}( $self, $conf ) ) {
    #        $self->logger->debug("Module $mod enabled");
    #        push @working, $mod;
    #    }
    #    else {
    #        $links[$i] = undef;
    #        $self->logger->error(
    #            "Module $mod can not be enabled: " . $self->error );
    #    }
    #}
    $self->addRoute( links     => 'links',  ['GET'] );
    $self->addRoute( 'psgi.js' => 'sendJs', ['GET'] );

    my $portal = $conf->{portal};
    $portal =~ s#https?://([^/]*).*#$1#;
    $self->csp(
        "default-src 'self' $portal;frame-ancestors 'none';form-action 'self';"
    );

    # The new interface stylesheets are extracted to real files (covered by
    # 'self'), but MUI/Emotion also inserts <style> elements at runtime.
    # 'unsafe-inline' on style-src allows them without a fragile hash that a
    # future Emotion version could invalidate. Inline "style=" ATTRIBUTES stay
    # forbidden through style-src-attr 'none', so the "no inline style" rule the
    # code follows is still enforced. img-src also trusts the portal, which
    # serves the application logos shown in the menu editor.
    $self->betaCsp( "default-src 'self' $portal;"
          . "style-src 'self' 'unsafe-inline';style-src-attr 'none';"
          . "img-src 'self' data: $portal;font-src 'self' data:;"
          . "frame-ancestors 'none';form-action 'self';" );

    # Set asset tag from version and optional salt, like the portal does
    require MIME::Base64;
    require Digest::SHA;
    $self->cacheTag(
        substr(
            MIME::Base64::encode_base64url(
                Digest::SHA::hmac_sha256(
                    $VERSION . ( $conf->{cacheTagSalt} // '' ),
                    $conf->{key} // ''
                )
            ),
            0, 8
        )
    );

    # Avoid restricted users to access configuration by default route
    my $defaultMod = $self->{defaultModule} =
      $self->{defaultModule} || $enabledModules[0];
    $self->logger->debug("Default module -> $defaultMod");
    my ($index) =
      grep { $enabledModules[$_] eq $defaultMod } ( 0 .. $#enabledModules );
    $index //= 0;
    $self->logger->debug("Default index -> $index");
    $self->defaultRoute( $self->loadedPlugins->[$index]->defaultRoute );

    # The new interface opens on a home page summarizing the enabled modules.
    # The historical one has none: it keeps the default module page.
    $self->{defaultTpl} = $self->defaultRoute =~ s/\.html$//r;
    $self->addRoute( 'home.html' => 'home', ['GET'] );
    $self->defaultRoute('home.html');

    $self->links( [] );
    for ( my $i = 0 ; $i < @links ; $i++ ) {
        next unless ( defined $links[$i] );
        push @{ $self->links },
          {
            target => $self->loadedPlugins->[$i]->defaultRoute,
            title  => $links[$i],
            icon   => $self->loadedPlugins->[$i]->icon,
          };
    }

    $self->menuLinks( [] );
    if (
        my $portal =
        $conf->{cfgNum}
        ? Lemonldap::NG::Handler::PSGI::Main->tsv->{portal}->()
        : $conf->{portal}
      )
    {
        $portal = $self->customPortalUrl || $portal;
        push @{ $self->menuLinks },
          {
            target => $portal,
            title  => 'backtoportal',
            icon   => 'home'
          },
          {
            target => "$portal?logout=1",
            title  => 'logout',
            icon   => 'log-out'
          };
    }
    1;
}

sub tplParams {
    my ( $self, $req ) = @_;
    my $res = eval {
        $self->hLoadedPlugins->{viewer}->brwRule->( $req, $req->{userData} );
    } || 0;
    return (
        VERSION      => $VERSION,
        ALLOWBROWSER => $res,
        DOC_PREFIX   => ( $self->{docPrefix} || '/doc' ),
        CACHE_TAG    => $self->cacheTag,
        BETA_UI      => $self->betaUi($req),
    );
}

sub javascript {
    my ( $self, $req ) = @_;
    my $res = eval {
             $self->hLoadedPlugins->{viewer}
          && $self->hLoadedPlugins->{viewer}
          ->diffRule->( $req, $req->{userData} );
    } || 0;
    print STDERR $@ if $@;
    my $impPrefix = $self->{impersonationPrefix} || 'real_';
    my $ttl       = $self->{timeout}             || 72000;
    my $docPrefix = $self->{docPrefix}           || '/doc';

    # Notification format (JSON or XML, see oldNotifFormat), used by the new
    # interface to propose the right syntax when creating a notification
    my $notifFormat =
      eval { $self->hLoadedPlugins->{notifications}->notifFormat } || '';
    $notifFormat = 'JSON' unless $notifFormat eq 'XML';

    return
'var formPrefix=staticPrefix+"forms/";var confPrefix=scriptname+"confs/";var viewPrefix=scriptname+"view/";'
      . "var allowDiff=$res;"
      . "var sessionTTL=$ttl;"
      . "var version='$VERSION';"
      . "var impPrefix='$impPrefix';"
      . "var notifFormat='$notifFormat';"
      . "var docPrefix='$docPrefix';"
      . ( $self->links ? 'var links=' . to_json( $self->links ) . ';' : '' )
      . (
        $self->menuLinks
        ? 'var menulinks=' . to_json( $self->menuLinks ) . ';'
        : ''
      );
}

## @method boolean betaUi($req)
# Return true if the user opted in the new (beta) manager interface.
# The cookie value is only tested against "1": it must never be used to
# build a path.
#
# @param $req Lemonldap::NG::Common::PSGI::Request
# @return true if new interface is requested
sub betaUi {
    my ( $self, $req ) = @_;
    my $c = $req->cookies->{ +BETAUICOOKIE };
    return ( defined $c and $c eq '1' ) ? 1 : 0;
}

## @method PSGI-Response handler($req)
# Refuse state-changing requests sent by a browser from another origin
# (CSRF, #3876), then dispatch the request.
#
# Browsers add "Origin" to every non-GET request, and "Sec-Fetch-Site" to
# every HTTPS request; a page of another origin, even a sibling sub-domain,
# cannot hide or forge them. Both front ends call the Manager from its own
# pages, so they pass this check. Non-browser clients (scripts using the REST
# API, tests) send none of these headers and are not concerned.
#
# @param $req Lemonldap::NG::Common::PSGI::Request
# @return PSGI response
sub handler {
    my ( $self, $req ) = @_;
    if ( $req->method !~ /^(?:GET|HEAD|OPTIONS)$/
        and not $self->isSameOriginRequest($req) )
    {
        $self->logger->error( 'Cross-origin '
              . $req->method
              . ' request refused (Origin: '
              . ( $req->origin // '-' )
              . ', Sec-Fetch-Site: '
              . ( $req->env->{HTTP_SEC_FETCH_SITE} // '-' )
              . ')' );
        return $self->sendError( $req, 'Cross-origin request refused', 403 );
    }
    return $self->SUPER::handler($req);
}

## @method boolean isSameOriginRequest($req)
# Return true unless the request headers show that it was sent by a page of
# another origin.
#
# @param $req Lemonldap::NG::Common::PSGI::Request
# @return boolean
sub isSameOriginRequest {
    my ( $self, $req ) = @_;

    # Set by the browser itself: trust it when present
    if ( defined( my $site = $req->env->{HTTP_SEC_FETCH_SITE} ) ) {
        return ( $site eq 'same-origin' or $site eq 'none' ) ? 1 : 0;
    }

    # Not sent over plain HTTP nor by older browsers: compare the host name
    # of Origin with the requested one. Ports are ignored since a reverse
    # proxy often drops the port from the Host header.
    my $origin = $req->origin;
    return 1 unless defined $origin;
    my ($host) = $origin =~ m#^https?://([^/\s]+)$#i or return 0;
    my $norm = sub { lc( $_[0] ) =~ s/^\s+|\s+$//gr =~ s/:\d+$//r };
    $host = $norm->($host);
    foreach ( $req->env->{HTTP_HOST},
        split( /,/, $req->env->{HTTP_X_FORWARDED_HOST} // '' ) )
    {
        return 1 if ( defined $_ and $norm->($_) eq $host );
    }
    return 0;
}

sub home {
    my ( $self, $req ) = @_;
    return $self->sendHtml( $req,
        $self->betaUi($req) ? 'home' : $self->{defaultTpl} );
}

sub sendHtml {
    my ( $self, $req, $template, %args ) = @_;
    my $beta = $self->betaUi($req);

    # When the user opted in the new interface, look for templates in the
    # "new" subdirectory first. Templates missing there are silently served
    # from the standard directory by HTML::Template, which searches each
    # entry of "path" in order.
    # NB: the cookie is used as a boolean only, never interpolated in a path
    if ( !$args{templateDir} and $beta ) {
        my @dirs =
          ref $self->templateDir eq 'ARRAY'
          ? @{ $self->templateDir }
          : ( $self->templateDir );
        s#/+$## for @dirs;
        $args{templateDir} = [ ( map { "$_/new" } @dirs ), @dirs ];
    }
    my $res = $self->SUPER::sendHtml( $req, $template, %args );
    push @{ $res->[1] },
      'Content-Security-Policy' => ( $beta ? $self->betaCsp : $self->csp ),
      'X-Content-Type-Options'  => 'nosniff',
      'X-Frame-Options'         => 'DENY',
      'X-XSS-Protection'        => '1; mode=block';
    return $res;
}

sub loadPlugin {
    my ( $self, $plugin, $conf ) = @_;
    unless ($plugin) {
        require Carp;
        Carp::confess('Calling loadPugin without arg !');
    }
    my $obj;
    $plugin = "Lemonldap::NG::Manager$plugin" if ( $plugin =~ /^::/ );

    eval { Plack::Util::load_class($plugin) };
    if ($@) {
        $self->logger->error("$plugin load error: $@");
        return 0;
    }
    eval {
        $obj = $plugin->new( { p => $self, conf => $conf } );
        $self->logger->debug("Module $plugin loaded");
    };
    if ($@) {
        $self->error("Unable to build $plugin object: $@");
        return 0;
    }
    ( $obj and $obj->init($conf) ) or return 0;
    return $obj;
}

1;
__END__

=head1 NAME

=encoding utf8

Lemonldap::NG::Manager - Perl extension for managing Lemonldap::NG Web-SSO
system.

=head1 SYNOPSIS

Use any of Plack launcher. Example:

  #!/usr/bin/env plackup
  
  use Lemonldap::NG::Manager;
  
  # This must be the last instruction ! See PSGI for more
  Lemonldap::NG::Manager->run($opts);

=head1 DESCRIPTION

Lemonldap::NG::Manager provides a web interface to manage Lemonldap::NG Web-SSO
system.

The Perl part of Lemonldap::NG::Manager is the REST server. Web interface is
written in Javascript, using AngularJS framework and can be found in `site`
directory. The REST API is described in REST-API.md file provided in source tree.

Lemonldap::NG Manager uses L<Plack> to be CGI, FastCGI and so on compatible.
It inherits of L<Lemonldap::NG::Handler::PSGI::Router>

=head1 ORGANIZATION

Lemonldap::NG Manager contains 6 parts:

=over

=item Configuration management

=item Session explorer

=item Notification explorer

=item Second Factors manager

=item Configuration builder (see L<Lemonldap::NG::Manager::Build>

=item Command line interface (see L<Lemonldap::NG::Manager::Cli>

=back

=head2 Static files generation

`scripts/jsongenerator.pl` file uses Lemonldap::NG::Manager::Build::Attributes,
Lemonldap::NG::Manager::Build::Tree and Lemonldap::NG::Manager::Build::CTrees to generate

=over

=item `site/htdocs/static/struct.json`:

main file containing the tree view;

=item `site/htdocs/static/js/conftree.js`:

generates Virtualhosts, SAML and OpenID-Connect partners sub-trees;

=item `Lemonldap::NG::Common::Conf::ReConstants`:

constants used by all Perl manager components;

=item `Lemonldap::NG::Common::Conf::DefaultValues`:

constants used to read configuration.

=back

=head1 PARAMETERS

You can use a hash ref to override any LemonLDAP::NG parameter. Currently, you
can specify where your lemonldap-ng.ini file is:

  Lemonldap::NG::Manager->run( { confFile => '/path/to/lemonldap-ng.ini' } );

=head2 lemonldap-ng.ini parameters

You can override any configuration parameter in lemonldap-ng.ini, but some are
required and can't be set to global configuration (as any Lemonldap::NG module,
you can also fix them in $opts hash ref passed as argument to run() or new()).

  [manager]
  ;protection:     choose one of none, authenticate, manager as explain in
  ;                Lemonldap::NG::Handler::PSGI::Router doc.
  protection     = manager
  
  ;enabledModules: Modules to display. Default to `conf, sessions, notifications, 2ndFA`
  enabledModules = conf, sessions, notifications, 2ndFA
  
  ;logLevel:       choose one of error, warn, notice, info, debug
  ;                See Lemonldap::NG::Common::PSGI doc for more
  logLevel       = notice
  
  ;staticPrefix:   set here the URI path to static content
  ;                See Lemonldap::NG::Common::PSGI doc for more
  staticPrefix   = static/
  
  ;languages:      Available interface languages
  languages      = en, fr
  
  ;templateDir:    path to the directory containing HTML templates
  ;                See Lemonldap::NG::Common::PSGI doc for more
  templateDir    = /usr/share/lemonldap-ng/manager/

=head1 SEE ALSO

L<http://lemonldap-ng.org/>

=head1 AUTHORS

=over

=item LemonLDAP::NG team L<http://lemonldap-ng.org/team>

=back

=head1 BUG REPORT

Use OW2 system to report bug or ask for features:
L<https://gitlab.ow2.org/lemonldap-ng/lemonldap-ng/issues>

Note that if you want to post a ticket for a conf upload problem, please
see L<Lemonldap::NG::Manager::Conf::Parser> before.

=head1 DOWNLOAD

Lemonldap::NG is available at
L<https://lemonldap-ng.org/download>

=head1 COPYRIGHT AND LICENSE

See COPYING file for details.

This library is free software; you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation; either version 2, or (at your option)
any later version.

This program is distributed in the hope that it will be useful,
but WITHOUT ANY WARRANTY; without even the implied warranty of
MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
GNU General Public License for more details.

You should have received a copy of the GNU General Public License
along with this program.  If not, see L<http://www.gnu.org/licenses/>.

=cut
