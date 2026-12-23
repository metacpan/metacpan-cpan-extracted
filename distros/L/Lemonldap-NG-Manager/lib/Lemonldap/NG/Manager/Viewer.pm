package Lemonldap::NG::Manager::Viewer;

use strict;
use utf8;
use Mouse;
use Lemonldap::NG::Common::Conf::Constants;
use Lemonldap::NG::Common::UserAgent;
use URI::URL;

extends 'Lemonldap::NG::Manager::Conf';

has diffRule   => ( is => 'rw', default => sub { 0 } );
has brwRule    => ( is => 'rw', default => sub { 0 } );
has hiddenKeys => ( is => 'rw', default => sub { [] } );
has secretKeys => ( is => 'rw', default => sub { {} } );

our $VERSION = '2.24.0';

#############################
# I. INITIALIZATION METHODS #
#############################

use constant defaultRoute => 'viewer.html';
use constant icon         => 'eye-open';

has ua => ( is => 'rw' );

sub init {
    my ( $self, $conf ) = @_;
    $self->ua( Lemonldap::NG::Common::UserAgent->new($conf) );
    my $hd = "Lemonldap::NG::Handler::PSGI::Main";

    # Parse Diff activation rule
    $conf->{viewerAllowDiff} //= 0;
    $self->logger->debug(
        "Diff activation rule -> " . ( $conf->{viewerAllowDiff} ) );
    my $rule = $hd->buildSub( $hd->substitute( $conf->{viewerAllowDiff} ) );
    unless ($rule) {
        $self->logger->error(
            "Bad Diff activation rule -> " . $hd->tsv->{jail}->error );
        return 0;
    }
    $self->diffRule($rule);

    # Parse Browser activation rule
    $conf->{viewerAllowBrowser} //= 0;
    $self->logger->debug(
        "Browser activation rule -> " . ( $conf->{viewerAllowBrowser} ) );
    $rule = $hd->buildSub( $hd->substitute( $conf->{viewerAllowBrowser} ) );
    unless ($rule) {
        $self->logger->error(
            "Bad Browser activation rule -> " . $hd->tsv->{jail}->error );
        return 0;
    }
    $self->brwRule($rule);

    my $hiddenKeys = $conf->{viewerHiddenKeys} || '';
    $self->hiddenKeys( [ grep { length } split /[,\s]+/, $hiddenKeys ] );

    # Collect the attributes declared as passwords, to mask their value in the
    # viewer whatever viewerHiddenKeys contains (#3867)
    require Lemonldap::NG::Manager::Attributes;
    my $attrs = Lemonldap::NG::Manager::Attributes::attributes();
    $self->secretKeys( {
            map  { $_ => 1 }
            grep { ( $attrs->{$_}->{type} // '' ) eq 'password' } keys %$attrs
        }
    );

    my @enabledKeys = ();
    my @keys        = qw(virtualHosts samlIDPMetaDataNodes samlSPMetaDataNodes
      applicationList oidcOPMetaDataNodes oidcRPMetaDataNodes
      casSrvMetaDataNodes casAppMetaDataNodes sfExtra
      authChoiceModules grantSessionRules combModules
      openIdIDPList keyNodes);

    foreach (@keys) {

        # Ignore hidden ConfTree Primary Keys
        push @enabledKeys, $_
          unless ( $hiddenKeys =~ /\b$_\b/ );
    }

    # Forbid hidden keys
    foreach ( @{ $self->hiddenKeys } ) {
        $self->addRoute(
            view => { ':cfgNum' => { $_ => 'rejectKey' } },
            ['GET']
        );
    }

    # HTML templates
    $self->addRoute( 'viewer.html', undef, ['GET'] )
      ->addRoute( 'viewDiff.html', undef, ['GET'] )

      # READ
      # Special keys
      ->addRoute(
        view => {
            ':cfgNum' => \@enabledKeys
        },
        ['GET']
      )

      # Difference between confs
      ->addRoute(
        view => { diff => { ':conf1' => { ':conf2' => 'viewDiff' } } } )

      # Other keys
      ->addRoute( view => { ':cfgNum' => { '*' => 'viewKey' } }, ['GET'] );
    return 1;
}

sub getConfByNum {
    my ( $self, $cfgNum, @args ) = @_;
    $self->SUPER::getConfByNum( $cfgNum, @args );
}

# getConfKey() feeds the single-key viewer route (viewKey). Mask the value of
# every password attribute, at any depth, so a viewer user never reads a secret
# even when it is nested in a metadata node (#3867). The Manager editor and the
# full export keep their own getConfKey/currentConf and are not affected.
sub getConfKey {
    my ( $self, $req, $key, @args ) = @_;
    my $value = $self->SUPER::getConfKey( $req, $key, @args );
    return $value if $req->error;
    return $self->_maskSecrets( $key, $value );
}

# Return a copy of $value where the value of any password attribute is replaced
# by '_Hidden_'. $key is the attribute name $value was read under (undef inside
# an array).
sub _maskSecrets {
    my ( $self, $key, $value ) = @_;
    return '_Hidden_' if defined $key and $self->secretKeys->{$key};
    if ( ref($value) eq 'HASH' ) {
        return { map { $_ => $self->_maskSecrets( $_, $value->{$_} ) }
              keys %$value };
    }
    if ( ref($value) eq 'ARRAY' ) {
        return [ map { $self->_maskSecrets( undef, $_ ) } @$value ];
    }
    return $value;
}

# Remove viewerHiddenKeys from the full configuration export (#3621)
sub fullConf {
    my ( $self, $req ) = @_;
    my $conf = $self->currentConf;
    return $conf unless $conf;
    my %hidden = map { $_ => 1 } @{ $self->hiddenKeys };
    return _filterHiddenKeys( $conf, \%hidden );
}

sub viewDiff {
    my ( $self, $req, @path ) = @_;

    # Check Diff activation rule
    unless ( $self->diffRule->( $req, $req->{userData} ) ) {
        my $user = $req->{userData}->{_whatToTrace} || 'anonymous';
        $self->auditLog(
            $req,
            code    => "CONF_COMPARISON_REFUSED",
            message => ("$user is not authorized to compare configurations"),
            user    => $user,
        );
        return $self->sendJSONresponse( $req, { 'value' => '_Hidden_' } );
    }

    return $self->sendError( $req, 'to many arguments in path info', 400 )
      if (@path);
    my @cfgNum =
      ( scalar( $req->param('conf1') ), scalar( $req->param('conf2') ) );
    my @conf;
    $self->logger->debug(" Loading confs");

    # Load the 2 configurations
    for ( my $i = 0 ; $i < 2 ; $i++ ) {
        if ( %{ $self->currentConf }
            and $cfgNum[$i] == $self->currentConf->{cfgNum} )
        {
            $conf[$i] = $self->currentConf;
        }
        else {
            $conf[$i] = $self->confAcc->getConf(
                { cfgNum => $cfgNum[$i], raw => 1, noCache => 1 } );
            return $self->sendError(
                $req,
"Configuration $cfgNum[$i] not available $Lemonldap::NG::Common::Conf::msg",
                400
            ) unless ( $conf[$i] );
        }
    }
    require Lemonldap::NG::Manager::Conf::Diff;
    my @res =
      $self->Lemonldap::NG::Manager::Conf::Diff::diff( $conf[0], $conf[1] );

    # Remove hidden keys, at any level: the diff is nested
    $self->logger->debug("Deleting hidden Conf keys...");
    my %hidden = map { $_ => 1 } @{ $self->hiddenKeys };
    @res = map { _filterHiddenKeys( $_, \%hidden ) } @res;

    # Mask password attributes too, at any depth (#3867)
    @res = map { $self->_maskSecrets( undef, $_ ) } @res;
    return $self->sendJSONresponse( $req, [@res] );
}

# Return a copy of $data without the hidden keys. The diff shares its
# sub-structures with the configurations (possibly the current one), so
# they must not be modified in place
sub _filterHiddenKeys {
    my ( $data, $hidden ) = @_;
    if ( ref($data) eq 'HASH' ) {
        return {
            map  { $_ => _filterHiddenKeys( $data->{$_}, $hidden ) }
            grep { !$hidden->{$_} } keys %$data
        };
    }
    if ( ref($data) eq 'ARRAY' ) {
        return [ map { _filterHiddenKeys( $_, $hidden ) } @$data ];
    }
    return $data;
}

sub rejectKey {
    my ( $self, $req, @args ) = @_;
    return $self->sendJSONresponse( $req, { 'value' => '_Hidden_' } );
}

sub viewKey {
    my ( $self, $req, @args ) = @_;
    $self->logger->debug("Viewer requested URI -> $req->{env}->{REQUEST_URI}");

    # Check Browser activation rule
    if ( $self->brwRule->( $req, $req->{userData} ) ) {
        $self->logger->debug(" No restriction");
        $self->SUPER::getKey( $req, @args );
    }
    else {
        # Compare the routed path (and not REQUEST_URI, which also contains
        # the query string: it could satisfy the whitelist from there)
        if ( $req->path =~ m%^/view/(?:latest|\d+/\w+)$% ) {
            $self->logger->debug(" $req->{env}->{REQUEST_URI} -> URI allowed");
            $self->SUPER::getKey( $req, @args );
        }
        else {
            $self->logger->debug(
                " $req->{env}->{REQUEST_URI} -> URI FORBIDDEN");
            my $user = $req->{userData}->{_whatToTrace} || 'anonymous';
            $self->auditLog(
                $req,
                code    => "CONF_BROWSING_REFUSED",
                message => ("$user is not authorized to browse configurations"),
                user    => $user,
            );
            $self->rejectKey( $req, @args );
        }
    }
}

1;
