package Lemonldap::NG::Portal::Plugins::LocationDetect;

use Mouse;
use List::MoreUtils                        qw/uniq/;
use Scalar::Util                           qw/blessed/;
use Lemonldap::NG::Portal::Main::Constants qw(PE_OK PE_ERROR);
extends qw(
  Lemonldap::NG::Portal::Main::Plugin
  Lemonldap::NG::Portal::Lib::SMTP
);

our $VERSION = '2.24.0';

has reader   => ( is => 'rw' );
has locales  => ( is => 'rw' );
has ipDetail => ( is => 'rw' );
has uaDetail => ( is => 'rw' );
use constant betweenAuthAndData => 'storeEnvironment';

sub init {
    my ($self) = @_;

    eval { use HTTP::BrowserDetect; };
    if ($@) {
        $self->logger->error("Can't load HTTP::BrowserDetect: $@");
        return 0;
    }

    eval { use MaxMind::DB::Reader; };
    if ($@) {
        $self->logger->error("Can't load MaxMind::DB::Reader: $@");
        return 0;
    }
    $self->addSessionDataToRemember( {
            # This field will be hidden from the user
            _location_detect_env => '__hidden__',
        }
    );

    my @languages = grep { length } split( /[\s,]+/,
             $self->conf->{locationDetectGeoIpLanguages}
          || $self->conf->{languages} );

    $self->reader(
        MaxMind::DB::Reader->new(
            file => $self->conf->{locationDetectGeoIpDatabase},
        )
    );
    $self->locales( \@languages );
    $self->ipDetail( $self->conf->{locationDetectIpDetail} || "city" );
    $self->uaDetail( $self->conf->{locationDetectUaDetail} || "browser" );
    return 1;
}

sub _normalize_lang {
    my $lang = lc( shift || '' );
    $lang =~ tr/_/-/;
    return 'zh-cn' if $lang eq 'zh';
    return $lang;
}

sub _get_localized {
    my ( $self, $req, $names ) = @_;
    return unless $names;

    # Index names by normalized language code so that portal-style codes
    # (pt_BR, zh) also match MaxMind codes (pt-BR, zh-CN)
    my %names_by_lang =
      map { _normalize_lang($_) => $names->{$_} } keys %$names;

    # Use the portal language only if it is allowed by
    # locationDetectGeoIpLanguages
    my $lang = _normalize_lang( $self->p->getLanguage($req) );
    if ( $lang && grep { _normalize_lang($_) eq $lang } @{ $self->locales } ) {
        return $names_by_lang{$lang} if $names_by_lang{$lang};
    }

    # Otherwise use the first configured language available in the database
    for my $locale ( @{ $self->locales } ) {
        my $normalized = _normalize_lang($locale);
        return $names_by_lang{$normalized} if $names_by_lang{$normalized};
    }

    # Last resort
    return $names->{en};
}

sub getUaInfo {
    my ( $self, $req ) = @_;

    my $ua         = HTTP::BrowserDetect->new( $req->user_agent );
    my $os         = $ua->os;
    my $os_display = $ua->os_string;
    if ( !$os ) {
        $os         = "unknown";
        $os_display = "Unknown";
    }
    my $browser         = $ua->browser;
    my $browser_display = $ua->browser_string;
    if ( !$browser ) {
        $browser         = "unknown";
        $browser_display = "Unknown";
    }

    # Select the correct amount of detail to store/display
    my ( $uaraw, $uadisplay );

    if ( $self->uaDetail eq "browser" ) {
        $uaraw     = "$browser/$os";
        $uadisplay = "$browser_display ($os_display)";
    }
    else {
        $uaraw     = "$os";
        $uadisplay = "$os_display";
    }

    $self->logger->debug(
"[LocationDetect] getUaInfo returns uaraw $uaraw and uadisplay $uadisplay"
    );
    return ( $uaraw, $uadisplay );
}

sub getIpInfo {
    my ( $self, $req ) = @_;

    # Try to detect type of GeoIP database
    my $type    = $self->reader->metadata->{database_type};
    my $hasCity = ( $type =~ /City/ );

    my $city_display    = "Unknown";
    my $city_code       = "unknown";
    my $country_display = "Unknown";
    my $country_code    = "unknown";

    my $record = eval { $self->reader->record_for_address( $req->address ) };
    if ($@) {
        my $msg = $@;
        if ( blessed($@) && $@->isa('Throwable::Error') ) {
            $msg = $@->message;
        }
        $self->logger->warn( "[LocationDetect] Could not resolve IP "
              . $req->address . ": "
              . $msg );
    }
    else {
        if ( $hasCity && $record->{city} ) {
            $city_code = $record->{city}{geoname_id} || "unknown";
            $city_display =
              $self->_get_localized( $req, $record->{city}{names} )
              || "Unknown";
        }
        if ( $record->{country} ) {
            $country_code = $record->{country}{iso_code} || "unknown";
            $country_display =
              $self->_get_localized( $req, $record->{country}{names} )
              || "Unknown";
        }
    }

    my ( $ipraw, $ipdisplay );
    if ( $self->ipDetail eq "city" ) {
        $ipraw     = "$city_code/$country_code";
        $ipdisplay = "$city_display ($country_display)";
    }
    else {
        $ipraw     = "$country_code";
        $ipdisplay = "$country_display";
    }

    $self->logger->debug(
"[LocationDetect] getIpInfo returns ipraw $ipraw and ipdisplay $ipdisplay"
    );
    return ( $ipraw, $ipdisplay );
}

sub storeEnvironment {
    my ( $self, $req ) = @_;

    my ( $uaraw, $uadisplay ) = $self->getUaInfo($req);
    my ( $ipraw, $ipdisplay ) = $self->getIpInfo($req);

    # This is the value we store in history for comparison
    $req->sessionInfo->{_location_detect_env} = "$uaraw/$ipraw";

    # This value is just for display
    $req->sessionInfo->{_location_detect_env_display} =
      "$uadisplay - $ipdisplay";
    $req->sessionInfo->{_location_detect_env_ua} = $uadisplay;
    $req->sessionInfo->{_location_detect_env_ip} = $ipdisplay;

    return PE_OK;
}

1;
