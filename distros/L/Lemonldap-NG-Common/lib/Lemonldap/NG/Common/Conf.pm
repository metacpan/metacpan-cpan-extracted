##@file
# Base package for Lemonldap::NG configuration system

##@class
# Implements Lemonldap::NG shared configuration system.
# In case of error or warning, the message is stored in the global variable
# $Lemonldap::NG::Common::Conf::msg
package Lemonldap::NG::Common::Conf;

use strict;
use utf8;
no strict 'refs';
use Lemonldap::NG::Common::Conf::Constants;    #inherits

# Import compacter
use Lemonldap::NG::Common::Conf::Compact;
*compactConf = \&Lemonldap::NG::Common::Conf::Compact::compactConf;

# TODO: don't import this big file, use a proxy
use Lemonldap::NG::Common::Conf::DefaultValues;    #inherits
use Lemonldap::NG::Common::Crypto
  ;    #link protected cipher Object "cypher" in configuration hash
use Config::IniFiles;
use Hash::Util::FieldHash qw(fieldhash);

#inherits Lemonldap::NG::Common::Conf::Backends::File
#inherits Lemonldap::NG::Common::Conf::Backends::DBI
#inherits Lemonldap::NG::Common::Conf::Backends::SOAP
#inherits Lemonldap::NG::Common::Conf::Backends::LDAP

our $VERSION = '2.24.0';
our $msg     = '';
our $iniObj;

# Placeholders replaced in the configurations returned by getConf() without
# "raw", indexed by configuration (entries are removed when the configuration
# is destroyed). saveConf() uses them to store the placeholders, not their
# values. See _restorePlaceholders()
fieldhash my %_replacedPlaceholders;

BEGIN {
    eval {
        require threads::shared;
        threads::shared::share($iniObj);
    };
}

## @cmethod Lemonldap::NG::Common::Conf new(hashRef arg)
# Constructor.
# Succeed if it has found a way to access to Lemonldap::NG configuration with
# $arg (or default file). It can be :
# - Nothing: default configuration file is tested,
# - { confFile => "/path/to/storage.conf" },
# - { Type => "File", dirName => "/path/to/conf/dir/" },
# - { Type => "DBI", dbiChain => "DBI:MariaDB:database=lemonldap-ng;host=1.2.3.4",
# dbiUser => "user", dbiPassword => "password" },
# - { Type => "SOAP", proxy => "https://auth.example.com/config" },
# - { Type => "LDAP", ldapServer => "ldap://localhost", ldapConfBranch => "ou=conf,ou=applications,dc=example,dc=com",
#  ldapBindDN => "cn=manager,dc=example,dc=com", ldapBindPassword => "secret"},
#
# $self->{type} contains the type of configuration access system and the
# corresponding package is loaded.
# @param $arg hash reference or hash table
# @return New Lemonldap::NG::Common::Conf object
sub new {
    my $class = shift;
    my $self  = bless {}, $class;
    if ( ref( $_[0] ) ) {
        %$self = %{ $_[0] };
    }
    else {
        if ( (@_) && $#_ % 2 == 1 ) {
            %$self = @_;
        }
    }
    unless ( $self->{mdone} ) {
        unless ( $self->{type} ) {

            # Use local conf to get configStorage and localStorage
            my $localConfAccessPrms =
              $self->getLocalConf( CONFSECTION, $self->{confFile}, 0 );

            if ( defined $localConfAccessPrms ) {
                %$self = ( %$self, %$localConfAccessPrms );
                $self->replacePlaceholders($localConfAccessPrms);

                # localConfAccessPrms might have changed so we need to
                # update $self
                %$self = ( %$self, %$localConfAccessPrms );
            }
        }
        unless ( $self->{type} ) {
            $msg .= "Error: configStorage: type is not defined.\n";
            return 0;
        }
        unless ( $self->{type} =~ /^[\w:]+$/ ) {
            $msg .= "Error: configStorage: type is not well formed.\n";
        }
        $self->{type} = "Lemonldap::NG::Common::Conf::Backends::$self->{type}"
          unless $self->{type} =~ /::/;
        eval "require $self->{type}";
        if ($@) {
            $msg .= "Error: failed to load $self->{type}: \n $@";
            return 0;
        }
        return 0 unless $self->prereq;
        $self->{mdone}++;
        $msg = "$self->{type} loaded.\n";
    }
    if ( $self->{localStorage} and not defined( $self->{refLocalStorage} ) ) {
        eval "use $self->{localStorage};";
        if ($@) {
            $msg .= "Error: Unable to load $self->{localStorage}: $@.\n";
        }

        # TODO: defer that until $> > 0 (to avoid creating local cache with
        # root privileges
        else {
            $self->{refLocalStorage} =
              $self->{localStorage}->new( $self->{localStorageOptions} );
        }
    }

    return $self;
}

## @method int saveConf(hashRef conf, hash args)
# Serialize $conf and call store().
# @param $conf Lemonldap::NG configuration hashRef
# @param %args Parameters
# @return Number of the saved configuration, <=0 in case of error.
sub saveConf {
    my ( $self, $conf, %args ) = @_;

    # noCache => 1 disables the localStorage fallback in lastCfg, so a stale
    # cached cfgNum cannot let us overwrite a newer central configuration.
    my $last = $self->lastCfg( { noCache => 1 } );

    # If configuration was modified, return an error
    if ( not $args{force} ) {
        if (   $conf->{cfgNum} ne $last
            || $args{cfgDate} && $args{cfgDate} ne $args{currentCfgDate} )
        {

            if ( $conf->{cfgNum} ne $last ) {
                $msg .=
                  "Configuration $last was changed since $conf->{cfgNum}.\n";
            }
            if ( $args{cfgDate} ) {
                $msg .=
                    "Configuration date $args{currentCfgDate}"
                  . " was changed since $args{cfgDate}.\n";
            }

            return CONFIG_WAS_CHANGED;
        }
        if ( $self->isLocked() or not $self->lock() ) {
            $msg .= "Configuration is locked.\n";
            return DATABASE_LOCKED;
        }
    }
    $conf->{cfgNum} = $last + 1 unless ( $args{cfgNumFixed} );
    delete $conf->{cipher};

    # Try to store configuration, with its placeholders if it was loaded
    # without "raw"
    my $tmp = $self->store( $self->_restorePlaceholders($conf) );

    unless ( $tmp > 0 ) {
        $msg .= "Error: Configuration $conf->{cfgNum} not stored.\n";
        $self->unlock();
        return ( $tmp ? $tmp : UNKNOWN_ERROR );
    }

    $msg .= "Configuration $conf->{cfgNum} stored.\n";
    $self->setDefault($conf);
    $self->setValuesFromEnv($conf);
    $self->compactConf($conf);

    if (    Lemonldap::NG::Handler::Main->can('tsv')
        and Lemonldap::NG::Handler::Main->tsv->{msgBrokerWriter} )
    {
        Lemonldap::NG::Handler::Main->tsv->{msgBrokerWriter}
          ->publish( $conf->{eventQueueName}, { action => 'newConf' } );
    }
    else {
        eval { Lemonldap::NG::Handler::Main->reload() };
    }

    $self->unlock();
    return $tmp;
}

## @method hashRef getConf(hashRef args)
# Get configuration from remote configuration storage system or from local
# cache if configuration has not been changed. If $args->{local} is set and if
# a local configuration is available, remote configuration is not tested.
#
# Uses lastCfg to test and getDBConf() to get the remote configuration
# @param $args Optional, contains {local=>1} or nothing
# @return Lemonldap::NG configuration
sub getConf {
    my ( $self, $args ) = @_;
    my $res;
    my $local                = $args->{local};
    my $cfgNum               = $args->{cfgNum};
    my $localPrm             = $args->{localPrm};
    my $noCache              = $args->{noCache};
    my $raw                  = $args->{raw};
    my $allow_cache_for_root = (
          $self->{localStorageOptions}
        ? $self->{localStorageOptions}->{allow_cache_for_root}
        : 0
    );

    # If running as UID=0, disabled the cache unless explicitely allowed
    if ( $> == 0 and !$allow_cache_for_root ) {
        $noCache = 1;
    }

    # Use only cache to get conf if $local is set
    if (   !$noCache
        and $local
        and ref( $self->{refLocalStorage} )
        and $res = $self->{refLocalStorage}->get('conf') )
    {
        $msg .= "Get configuration from cache without verification.\n";
    }

    # Check cfgNum in conf backend
    # Get conf in backend only if a newer configuration is available
    else {
        $cfgNum ||= $self->lastCfg( { noCache => $noCache } );
        unless ($cfgNum) {
            $msg .= "Error: No configuration available in backend.\n";
        }
        my $r;
        unless ( ref( $self->{refLocalStorage} ) ) {
            $msg .= "Get remote configuration (localStorage unavailable).\n";
            $r = $self->getDBConf( { cfgNum => $cfgNum } );
            return undef unless ( $r->{cfgNum} );
            $self->setDefault( $r, $localPrm );
            $self->setValuesFromEnv($r);
            $self->compactConf($r);
        }
        else {
            eval { $r = $self->{refLocalStorage}->get('conf') }
              if ( !$noCache );
            $msg .= "Warn: $@" if ($@);

            if (    ref($r)
                and $r->{cfgNum}
                and $cfgNum
                and $r->{cfgNum} == $cfgNum )
            {
                $msg .=
                  "Configuration unchanged, get configuration from cache.\n";
            }
            else {
                my $r2 = $self->getDBConf( { cfgNum => $cfgNum } );
                unless ( $r2->{cfgNum} ) {
                    $r = $self->{refLocalStorage}->get('conf') unless ($r);
                    $msg .=
                      $r
                      ? "Error: Using previous cached configuration\n"
                      : "Error: No configuration found in local cache\n";
                    return undef unless ($r);
                }
                else {
                    $r = $r2;
                }

                # Store configuration in cache
                $self->setLocalConf($r)
                  if (  $self->{refLocalStorage}
                    and ( !$noCache or $noCache != 1 )
                    and !$raw );
            }
        }

        # Return configuration hash
        $res = $r;
    }

    $self->setDefault( $res, $localPrm );
    $self->setValuesFromEnv($res);
    $self->compactConf($res);

    # Create cipher object and replace variable placeholder
    unless ($raw) {

        # Replacements are recorded, so that saveConf() never stores the
        # values of the placeholders
        my $replaced = [];
        $self->replacePlaceholders( $res, $replaced );
        $_replacedPlaceholders{$res} = $replaced if @$replaced;
        eval {
            $res->{cipher} = Lemonldap::NG::Common::Crypto->new( $res->{key} );
        };
        if ($@) {
            $msg .= "Bad key: $@. \n";
        }
    }

    return $res;
}

## @method hashRef setDefault(hashRef conf, hashRef localPrm)
# Set default params
# @param $conf Lemonldap::NG configuration hashRef
# @param $localPrm Local parameters
# @return conf
sub setDefault {
    my ( $self, $conf, $localPrm ) = @_;
    if ( defined $localPrm ) {
        $self->{localPrm} = $localPrm;
    }
    else {
        $localPrm = $self->{localPrm};
    }
    my $defaultValues =
      Lemonldap::NG::Common::Conf::DefaultValues->defaultValues();
    if ( $localPrm and %$localPrm ) {
        foreach my $k ( keys %$localPrm ) {
            $conf->{$k} = $localPrm->{$k};
        }
    }
    foreach my $k ( keys %$defaultValues ) {
        $conf->{$k} //= $defaultValues->{$k};
    }

    # Some parameters expect key name (example), not variable ($example)
    if ( defined $conf->{whatToTrace} ) {
        $conf->{whatToTrace} =~ s/^\$//;
    }

    return $conf;
}

sub setValuesFromEnv {
    my ( $self, $conf ) = @_;
    $conf->{hashedSessionStore} = $ENV{LLNG_HASHED_SESSION_STORE}
      if $ENV{LLNG_HASHED_SESSION_STORE};
    return $conf;
}

## @method hashRef getLocalConf(string section, string file, int loaddefault)
# Get configuration from local file
#
# @param $section Optional section name (default DEFAULTSECTION)
# @param $file Optional file name (default DEFAULTCONFFILE)
# @param $loaddefault Optional load default section parameters (default 1)
# @return Lemonldap::NG configuration
sub getLocalConf {
    my ( $self, $section, $file, $loaddefault ) = @_;
    my $r = {};

    $section ||= DEFAULTSECTION;
    $file ||=
         $self->{confFile}
      || $ENV{LLNG_DEFAULTCONFFILE}
      || DEFAULTCONFFILE;
    $loaddefault = 1 unless ( defined $loaddefault );
    my $cfg;

    # First, search if this file has been parsed
    unless ( $cfg = $iniObj->{$file} ) {

        # If default configuration cannot be read
        # - Error if configuration section is requested
        # - Silent exit for other section requests
        if ( open( my $fh, '<', $file ) ) {

            # Parse ini file
            $cfg = Config::IniFiles->new( -file => $fh, -allowcontinue => 1 );
            close($fh);
        }
        else {
            if ( $section eq CONFSECTION ) {
                $msg .=
"Cannot read $file to get configuration access parameters: $!\n";
                return $r;
            }
            return $r;
        }

        unless ( defined $cfg ) {
            $msg .= "Local config error: "
              . ( join "\n", @Config::IniFiles::errors ) . "\n";
            return $r;
        }

        # Check if default section exists
        unless ( $cfg->SectionExists(DEFAULTSECTION) ) {
            $msg .= "Default section (" . DEFAULTSECTION . ") is missing. \n";
            return $r;
        }

        # Check if configuration section exists
        if ( $section eq CONFSECTION and !$cfg->SectionExists(CONFSECTION) ) {
            $msg .= "Configuration section (" . CONFSECTION . ") is missing.\n";
            return $r;
        }
    }

    # First load all default section parameters
    if ($loaddefault) {
        foreach ( $cfg->Parameters(DEFAULTSECTION) ) {
            $r->{$_} = $cfg->val( DEFAULTSECTION, $_ );
            if ( $_ eq "require" ) {

                foreach my $require ( split /[,\s]+/, $r->{$_} ) {
                    eval { require $require };
                    $msg .= "Error: $@" if ($@);
                }
            }
            if (   $r->{$_} =~ /^[{\[].*[}\]]$/
                || $r->{$_} =~ /^sub\s*{.*}$/ )
            {
                eval "\$r->{$_} = $r->{$_}";
                if ($@) {
                    $msg .= "Warn: error in file $file: $@.\n";
                    return $r;
                }
            }
        }
    }

    # If we have an additional section to load
    if ( $section ne DEFAULTSECTION and $cfg->SectionExists($section) ) {

        # Check if requested section exists
        # Load section parameters
        foreach ( $cfg->Parameters($section) ) {
            $r->{$_} = $cfg->val( $section, $_ );

            # Remove spaces before and after value (#1488)
            $r->{$_} =~ s/^\s*(.+?)\s*/$1/;
            if ( $r->{$_} =~ /^[{\[].*[}\]]$/ || $r->{$_} =~ /^sub\s*{.*}$/ ) {
                eval "\$r->{$_} = $r->{$_}";
                if ($@) {
                    $msg .= "Warn: error in file $file: $@.\n";
                    return $r;
                }
            }
        }
    }

    $self->replacePlaceholders($r);
    return $r;
}

## @method void setLocalConf(hashRef conf)
# Store $conf in the local cache.
# @param $conf Lemonldap::NG configuration hashRef
sub setLocalConf {
    my ( $self, $conf ) = @_;
    eval { $self->{refLocalStorage}->set( "conf", $conf ) };
    $msg .= "Warn: $@\n" if ($@);
}

## @method hashRef getDBConf(hashRef args)
# Get configuration from remote storage system.
# @param $args hashRef that must contains a key "cfgNum" (number of the wanted
# configuration)
# @return Lemonldap::NG configuration hashRef
sub getDBConf {
    my ( $self, $args ) = @_;
    my $cfgNum = $args->{cfgNum};
    return undef unless $cfgNum;

    if ( $cfgNum < 0 ) {
        my @a = $self->available();
        $cfgNum =
            ( @a + $cfgNum > 0 )
          ? ( $a[ $#a + $cfgNum ] )
          : $a[0];
    }
    my $conf = $self->load($cfgNum);
    return undef if $conf == "-1";
    $msg .= "Get configuration $conf->{cfgNum}.\n"
      if ( defined $conf->{cfgNum} );
    return $conf;
}

sub _launch {
    my $self = shift;
    my $sub  = shift;
    my @res;
    eval {
        local $SIG{ALRM} = sub { die "TIMEOUT\n" };
        eval {
            alarm( $self->{confTimeout} || 10 );
            @res = &{ $self->{type} . "::$sub" }( $self, @_ );
        };
        alarm 0;
        die $@ if $@;
    };
    if ($@) {
        $msg .= $@;
        print STDERR "MSG $msg\n";
        return undef;
    }
    return wantarray ? (@res) : $res[0];
}

## @method boolean prereq()
# Call prereq() from the $self->{type} package.
# @return True if succeed
sub prereq {
    return shift->_launch( 'prereq', @_ );
}

## @method @ available()
# Call available() from the $self->{type} package.
# @return list of available configuration numbers
sub available {
    return shift->_launch( 'available', @_ );
}

## @method int lastCfg(hashRef args)
# Call lastCfg() from the $self->{type} package.
#
# When the backend call fails (returns undef/0) and a populated localStorage
# is available, returns the cfgNum of the cached configuration except if
# noCache is set.
#
# @param $args Optional hashRef, recognized keys: noCache
# @return Number of the last configuration available, 0 on failure
sub lastCfg {
    my ( $self, $args ) = @_;
    $args ||= {};
    my $r = $self->_launch('lastCfg');
    return $r if $r;

    if ( !$args->{noCache} and ref( $self->{refLocalStorage} ) ) {
        my $cached;
        eval { $cached = $self->{refLocalStorage}->get('conf') };
        $msg .= "Warn: $@\n" if $@;
        if ( ref($cached) and $cached->{cfgNum} ) {
            $msg .=
                "lastCfg failed, falling back to cached configuration "
              . "(cfgNum=$cached->{cfgNum}).\n";
            return $cached->{cfgNum};
        }
    }
    return 0;
}

## @method boolean lock()
# Call lock() from the $self->{type} package.
# @return True if succeed
sub lock {
    return shift->_launch( 'lock', @_ );
}

## @method boolean isLocked()
# Call isLocked() from the $self->{type} package.
# @return True if database is locked
sub isLocked {
    return shift->_launch( 'isLocked', @_ );
}

## @method boolean unlock()
# Call unlock() from the $self->{type} package.
# @return True if succeed
sub unlock {
    return shift->_launch( 'unlock', @_ );
}

## @method int store(hashRef conf)
# Call store() from the $self->{type} package.
# @param $conf Lemondlap configuration serialized
# @return Number of new configuration stored if succeed, 0 else.
sub store {
    return shift->_launch( 'store', @_ );
}

## @method load(int cfgNum, arrayRef fields)
# Call load() from the $self->{type} package.
# @return Lemonldap::NG Configuration hashRef if succeed, 0 else.
sub load {
    return shift->_launch( 'load', @_ );
}

## @method boolean delete(int cfgNum)
# Call delete() from the $self->{type} package.
# @param $cfgNum Number of configuration to delete
# @return True if succeed
sub delete {
    my ( $self, $c ) = @_;
    my @a = $self->available();
    if ( grep( /^$c$/, @a ) ) {
        return $self->_launch( 'delete', $c );
    }
    else {
        return 0;
    }
}

sub logError {
    return shift->_launch( 'logError', @_ );
}

sub _substPlaceHolders {
    my ( $self, $string, $placeholder_config ) = @_;
    return $string unless $string;

    while ( my ( $key, $value ) = each %$placeholder_config ) {
        $string =~ s/%\Q$key\E:(.*?)%/$value->($1)/ge;
    }
    return $string;
}

## @method void replacePlaceholders(res: LLNG_Conf, arrayRef replaced)
#
# Recursively replace %SERVERENV:VariableName% by $ENV{VariableName} value
# @param $conf Configuration (or local configuration) hashRef
# @param $replaced Optional arrayRef where the replacements are recorded, see
# _restorePlaceholders()
sub replacePlaceholders {
    my ( $self, $conf, $replaced ) = @_;

    my $placeholder_config = {};
    if ( $self->{useServerEnv} ) {
        $placeholder_config->{SERVERENV} = sub { $ENV{ $_[0] } };
    }
    if ( my $moduleList = $self->{configPlaceHolderModules} ) {
        for my $moduledef ( split( /[,\s]+/, $moduleList ) ) {
            if ( my ( $prefix, $module ) =
                $moduledef =~ /(\w+)\s*=\s*([\w:]+)/ )
            {
                eval "require $module";
                $placeholder_config->{$prefix} =
                  sub { $module->replace( $self, $_[0] ) };
            }
        }
    }

    return $self->_replacePlaceholder_recurse( $conf, $placeholder_config,
        $replaced );
}

## @method string hasPlaceholders(data)
#
# Look for placeholders that replacePlaceholders() may expand in $data (a
# string or a hash/array structure, keys included): %SERVERENV:...%, whatever
# useServerEnv says, and the prefixes of configPlaceHolderModules. Used to
# refuse such values in configuration data that does not come from an
# administrator (OIDC dynamic registration for example)
#
# @return the first string containing a placeholder, undef otherwise
sub hasPlaceholders {
    my ( $self, $data ) = @_;
    my @prefixes = ('SERVERENV');
    if ( ref($self) and my $moduleList = $self->{configPlaceHolderModules} ) {
        for my $moduledef ( split( /[,\s]+/, $moduleList ) ) {
            if ( my ($prefix) = $moduledef =~ /(\w+)\s*=\s*[\w:]+/ ) {
                push @prefixes, $prefix;
            }
        }
    }
    my $re = '%(?:' . join( '|', map { quotemeta } @prefixes ) . '):';
    $re = qr/$re/;
    my @todo = ($data);
    while (@todo) {
        my $item = shift @todo;
        if ( ref $item eq 'HASH' ) {
            push @todo, %$item;
        }
        elsif ( ref $item eq 'ARRAY' ) {
            push @todo, @$item;
        }
        elsif ( defined $item and !ref $item and $item =~ $re ) {
            return $item;
        }
    }
    return;
}

sub _replacePlaceholder_recurse {
    my ( $self, $conf, $placeholder_config, $replaced, @path ) = @_;
    if ( ref $conf eq 'HASH' ) {
        foreach my $oldkey ( keys %$conf ) {
            my $key = $self->_substPlaceHolders( $oldkey, $placeholder_config );
            if ( $key ne $oldkey ) {
                $conf->{$key} = delete $conf->{$oldkey};
                push @$replaced,
                  { path => [@path], key => $key, raw => $oldkey }
                  if $replaced;
            }
            next unless ( $conf->{$key} );
            if ( ref $conf->{$key} ) {
                $self->_replacePlaceholder_recurse( $conf->{$key},
                    $placeholder_config, $replaced, @path, $key );
            }
            else {
                my $raw = $conf->{$key};
                $conf->{$key} =
                  $self->_substPlaceHolders( $raw, $placeholder_config );
                push @$replaced,
                  {
                    path  => [ @path, $key ],
                    value => $conf->{$key},
                    raw   => $raw
                  }
                  if ( $replaced and ( $conf->{$key} // '' ) ne $raw );
            }
        }
    }
    elsif ( ref $conf eq 'ARRAY' ) {
        for ( my $i = 0 ; $i < @$conf ; $i++ ) {
            if ( ref $conf->[$i] ) {
                $self->_replacePlaceholder_recurse( $conf->[$i],
                    $placeholder_config, $replaced, @path, $i );
            }
            else {
                my $raw = $conf->[$i];
                $conf->[$i] =
                  $self->_substPlaceHolders( $raw, $placeholder_config );
                push @$replaced,
                  { path => [ @path, $i ], value => $conf->[$i], raw => $raw }
                  if (  $replaced
                    and defined $raw
                    and ( $conf->[$i] // '' ) ne $raw );
            }
        }
    }
}

## @method hashRef _restorePlaceholders(hashRef conf)
# If $conf was returned by getConf() without "raw", return a copy of it where
# the values and keys resolved from placeholders, if they were not modified
# since, are replaced by their placeholders again. Otherwise return $conf.
# This prevents a configuration loaded, modified and saved from storing the
# values of its placeholders (secrets kept in environment variables,...)
# @param $conf Lemonldap::NG configuration hashRef
# @return configuration to store
sub _restorePlaceholders {
    my ( $self, $conf ) = @_;
    my $replaced = $_replacedPlaceholders{$conf};
    return $conf unless ( $replaced and @$replaced );

    # Copy only the containers that are modified, the caller keeps its
    # configuration with resolved values
    my $copy   = {%$conf};
    my $copied = {};
    my $restored;

    # Values first, then keys from the deepest ones, since paths contain
    # resolved keys
    foreach my $r (
        ( grep { exists $_->{value} } @$replaced ),
        reverse grep { exists $_->{key} } @$replaced
      )
    {
        my @path = @{ $r->{path} };
        my $last = exists $r->{value} ? pop @path : undef;
        my $c    = _copyPath( $copy, $copied, @path ) or next;
        if ( exists $r->{value} ) {
            my $v;
            if ( ref $c eq 'HASH' ) {
                next unless exists $c->{$last};
                $v = \$c->{$last};
            }
            elsif ( ref $c eq 'ARRAY' ) {
                next unless $last < @$c;
                $v = \$c->[$last];
            }
            else {
                next;
            }
            next
              unless ( defined $$v
                and !ref $$v
                and $$v eq ( $r->{value} // '' ) );
            $$v = $r->{raw};
        }
        else {
            next
              unless ( ref $c eq 'HASH'
                and exists $c->{ $r->{key} }
                and !exists $c->{ $r->{raw} } );
            $c->{ $r->{raw} } = delete $c->{ $r->{key} };
        }
        $restored++;
    }
    $msg .= "$restored placeholder(s) restored before saving.\n" if $restored;
    return $copy;
}

# Return the container found at @path in $copy, after having replaced it and
# its parents by shallow copies (once, $copied stores the copied paths)
sub _copyPath {
    my ( $copy, $copied, @path ) = @_;
    my $c  = $copy;
    my $id = '';
    foreach my $p (@path) {
        my $child;
        if ( ref $c eq 'HASH' ) {
            return undef unless exists $c->{$p};
            $child = \$c->{$p};
        }
        elsif ( ref $c eq 'ARRAY' and $p =~ /^\d+$/ and $p < @$c ) {
            $child = \$c->[$p];
        }
        else {
            return undef;
        }
        $id .= "\0$p";
        unless ( $copied->{$id}++ ) {
            if    ( ref $$child eq 'HASH' )  { $$child = {%$$child} }
            elsif ( ref $$child eq 'ARRAY' ) { $$child = [@$$child] }
            else                             { return undef }
        }
        $c = $$child;
    }
    return $c;
}

1;
__END__

=head1 NAME

=encoding utf8

Lemonldap::NG::Common::Conf - Perl extension written to manage Lemonldap::NG
Web-SSO configuration.

=head1 SYNOPSIS

  use Lemonldap::NG::Common::Conf;
  # Lemonldap::NG::Common::Conf reads loacl configuration from lemonldap-ng.ini.
  # Parameters can be overridden in a hash:
  my $confAccess = new Lemonldap::NG::Common::Conf(
              {
                  type=>'File',
                  dirName=>"/tmp/",

                  # To use local cache, set :
                  localStorage => "Cache::FileCache",
                  localStorageOptions = {
                      'namespace' => 'lemonldap-ng-config',
                      'default_expires_in' => 600,
                      'directory_umask' => '007',
                      'cache_root' => '/tmp',
                      'cache_depth' => 5,
                  },
              },
    ) or die "Unable to build Lemonldap::NG::Common::Conf, see Apache logs";
  # Next, get global configuration. Note that local parameters override global
  # ones
  my $config = $confAccess->getConf();

=head1 DESCRIPTION

Lemonldap::NG::Common::Conf is used by all Lemonldap::NG packages to access to
local/global configuration.

=head2 SUBROUTINES

=over

=item * B<new> (constructor)

It can takes any Lemonldap::NG parameter to override configuration. The
'confFile' parameter can be used to override lemonldap-ng.ini path.
Examples:

=over

=item * B<Set another lemonldap-ng.ini file>
  $confAccess = new Lemonldap::NG::Common::Conf(
                  { confFile => '/opt/lemonldap-ng.ini' } );
=item * B<Override global storage>:
  $confAccess = new Lemonldap::NG::Common::Conf(
                  {
                    type    => 'File',
                    dirName => '/var/lib/lemonldap-ng/conf',
                   });

=back

=item * B<getConf>: returns a hash reference to the configuration. it takes
a hash reference as first argument containing 2 optional parameters:

=over

=item * C<cfgNum => $number>: the number of the configuration wanted. If this
argument is omitted, the last configuration is returned.

=back

=item * B<saveConf>: stores the Lemonldap::NG configuration passed in argument
(hash reference). it returns the number of the new configuration.

=back

=head1 SEE ALSO

L<http://lemonldap-ng.org/>

=head1 AUTHORS

=over

=item LemonLDAP::NG team L<http://lemonldap-ng.org/team>

=back

=head1 BUG REPORT

Use OW2 system to report bug or ask for features:
L<https://gitlab.ow2.org/lemonldap-ng/lemonldap-ng/issues>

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
