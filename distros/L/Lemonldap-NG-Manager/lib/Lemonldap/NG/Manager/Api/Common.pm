package Lemonldap::NG::Manager::Api::Common;

our $VERSION = '2.24.0';

package Lemonldap::NG::Manager::Api;

use strict;
use Exporter 'import';
use Lemonldap::NG::Manager::Build::Attributes;
use Lemonldap::NG::Manager::Build::CTrees;
use Lemonldap::NG::Manager::Attributes ();
use Lemonldap::NG::Common::Conf::ReConstants ();

our @EXPORTS = qw(&_listAttributes);

# use Scalar::Util 'weaken'; ?

my @arrayize = qw(
  oidcRPMetaDataOptionsRedirectUris
  oidcRPMetaDataOptionsPostLogoutRedirectUris
  oidcRPMetaDataOptionsAdditionalAudiences
  casAppMetaDataOptionsService
  oidcRPMetaDataOptionsRequestUris
);

sub _mustArrayizeOption {
    my ( $self, $option ) = @_;
    return ( grep { $_ eq $option } @arrayize ) ? 1 : 0;
}

sub _isSimpleKeyValueHash {
    my ( $self, $hash ) = @_;
    return 0 if ( ref($hash) ne "HASH" );

    foreach ( keys %$hash ) {
        return 0 if ( ref( $hash->{$_} ) ne '' || ref($_) ne '' );
    }

    return 1;
}

sub _getDefaultValues {
    my ( $self, $rootNode ) = @_;
    my @allAttrs = $self->_listAttributes($rootNode);

    # Generated attributes: they include those declared by plugins
    my $defaultAttrs = Lemonldap::NG::Manager::Attributes::attributes();
    my $attrs        = {};

    foreach my $attr (@allAttrs) {
        $attrs->{$attr} = $defaultAttrs->{$attr}->{default}
          if ( defined $defaultAttrs->{$attr}
            && defined $defaultAttrs->{$attr}->{default} );
    }

    return $attrs;
}

sub _hasAllowedAttributes {
    my ( $self, $attributes, $rootNode ) = @_;
    my @allowedAttributes = $self->_listAttributes($rootNode);

    foreach my $attribute ( keys %{$attributes} ) {
        if ( length( ref($attribute) ) ) {
            return {
                res => "ko",
                msg => "Invalid input: Attribute $attribute is not a string."
            };
        }
        unless ( grep { $_ eq $attribute } @allowedAttributes ) {
            return {
                res => "ko",
                msg => "Invalid input: Attribute $attribute does not exist."
            };
        }
    }

    return { res => "ok" };
}

sub _listAttributes {
    my ( $self, $rootNode ) = @_;
    my $mainTree   = Lemonldap::NG::Manager::Build::CTrees::cTrees();
    my $rootNodes  = [ grep { ref($_) eq "HASH" } @{ $mainTree->{$rootNode} } ];
    my @attributes = map { $self->_listNodeAttributes($_) } @$rootNodes;

    # Build::CTrees only knows core options. Options declared by plugins are
    # merged into the tree by llng-build-manager-files and only end up in the
    # generated files: the node keys regexp of ReConstants and the attributes
    # of Manager::Attributes. Add the options found there.
    my ($prefix) = $rootNode =~ /^(\w+?)MetaDataNode$/;
    my $keys;
    {
        no strict 'refs';
        $keys = ${"Lemonldap::NG::Common::Conf::ReConstants::${rootNode}Keys"};
    }
    if ( $prefix and $keys ) {
        my %known = map { $_ => 1 } @attributes;
        push @attributes, sort grep {
                  !$known{$_}
              and /^${prefix}MetaDataOptions/
              and /^(?:$keys)$/
        } keys %{ Lemonldap::NG::Manager::Attributes::attributes() };
    }

    return @attributes;
}

sub _listNodeAttributes {
    my ( $self, $node ) = @_;
    my @attributes =
      map { ref($_) eq "HASH" ? $self->_listNodeAttributes($_) : $_ }
      @{ $node->{nodes} };

    return @attributes;
}

sub _translateOptionApiToConf {
    my ( $self, $optionName, $prefix ) = @_;

    # For consistency
    $optionName =~ s/^clientId$/clientID/;

    return $prefix . "MetaDataOptions" . ( ucfirst $optionName );
}

sub _translateOptionConfToApi {
    my ( $self, $optionName ) = @_;
    $optionName =~ s/^(\w+)MetaDataOptions//;

    $optionName = lcfirst $optionName;

    # iDToken looks ugly
    $optionName =~ s/^iDToken/IDToken/;

    # For consistency
    $optionName =~ s/^clientID/clientId/;
    return $optionName;
}

sub _translateValueConfToApi {
    my ( $self, $optionName, $optionValue ) = @_;

    if ( $self->_mustArrayizeOption($optionName) ) {
        return [ split( /\s+/, $optionValue, ) ];
    }
    else {
        return $optionValue;
    }
}

sub _translateValueApiToConf {
    my ( $self, $optionName, $optionValue ) = @_;

    if ( $self->_mustArrayizeOption($optionName) ) {
        die "$optionName is not an array\n"
          unless ( ref($optionValue) eq "ARRAY" );
        return join( ' ', @{$optionValue} );
    }

    # Translate JSON booleans to integers
    elsif ( JSON::is_bool($optionValue) ) {
        return $optionValue ? 1 : 0;
    }
    else {
        return $optionValue;
    }
}

sub _getRegexpFromPattern {
    my ( $self, $pattern ) = @_;
    return unless ( $pattern =~ /[\w\.\-\*]+/ );

    # . is allowed, and must be escaped
    $pattern =~ s/\./\\\./g;
    $pattern =~ s/\*/\.\*/g;

    # anchor string, unless * was provided
    $pattern = "^$pattern\$" if ( $pattern =~ /\*/ );

    return qr/$pattern/;
}

sub _getPersistentMod {
    my ($self) = @_;
    my $mod = $self->sessionTypes->{persistent};
    $mod->{options}->{backend} = $mod->{module};
    return $mod;
}

sub _getSSOMod {
    my ($self) = @_;
    my $mod = $self->sessionTypes->{global};
    $mod->{options}->{backend} = $mod->{module};
    return $mod;
}

# Latest configuration, to read or to modify and save with _saveApplyConf().
# It is loaded raw, as the manager web interface does: its placeholders
# (%SERVERENV:...%) are returned and saved as is, never replaced by their
# values (secrets kept in environment variables,...)
sub _getConf {
    my ($self) = @_;
    return $self->_confAcc->getConf( { noCache => 1, raw => 1 } );
}

# Save the modified configuration with its metadata (author, date, log), as
# the manager web interface does, then audit and apply it
sub _saveApplyConf {
    my ( $self, $req, $conf, $confKey ) = @_;

    # API client identity (OAuth2 client ID, user, web server basic auth)
    my $user = $self->p->userId($req);
    $user = $req->env->{REMOTE_USER}
      if ( $user eq 'anonymous' and $req->env->{REMOTE_USER} );

    my $log = '[API] ' . $req->method . ' ' . $req->path_info;
    $log .= " ($confKey)"
      if ( defined $confKey and $req->path_info !~ m#/\Q$confKey\E$# );

    $conf->{cfgAuthor}   = $user;
    $conf->{cfgAuthorIP} = $req->address;
    $conf->{cfgDate}     = time;
    $conf->{cfgVersion}  = $Lemonldap::NG::Manager::VERSION;
    $conf->{cfgLog}      = $log;

    my $s = $self->_confAcc->saveConf($conf);
    if ( $s > 0 ) {
        $self->auditLog(
            $req,
            message => "User $user has stored conf $s: $log",
            code    => "CONF_STORED",
            user    => $user,
            cfgNum  => $s,
        );
        $self->applyConf($conf);
    }
    else {
        $self->logger->error( "[API] Unable to store configuration ($s): "
              . ( $Lemonldap::NG::Common::Conf::msg // '' ) );
    }
    return $s;
}

sub _merge_hash {
    my ( $self, $conf, $option, $provider, $hash_to_merge ) = @_;

    while ( my ( $key, $value ) = each %{$hash_to_merge} ) {
        if ( defined $value ) {
            $conf->{$option}->{$provider}->{$key} = $value;
        }
        else {
            delete $conf->{$option}->{$provider}->{$key};
        }
    }
    return;
}

1;
