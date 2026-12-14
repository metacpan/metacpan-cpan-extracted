package CGI::Lingua;

use warnings;
use strict;

use Carp ();	# fully qualified calls: nothing imported into this package
use Object::Configure 0.25;
use Params::Get 0.17;	# 0.15 fast-path: unblessed hashref returned directly
use Readonly;
use Scalar::Util ();	# fully qualified, so $obj->blessed() is not a method
use JSON::MaybeXS ();	# the fastest JSON library installed
use Class::Autouse qw{
	Locale::Language
	Locale::Object::Country
	Locale::Object::DB
	I18N::AcceptLanguage
};

our $VERSION = '0.89';

# Post-release roadmap (from the 0.87 gap analysis).
#
# Upstream services
#
# Features
# TODO: native_name() ("Francais" for French, in that language's script),
#	plus bcp47() / lang_attribute() for the HTML lang attribute.
# TODO: Number, currency and date formatting helpers from the negotiated
#	locale (CLDR via Locale::CLDR, optional).
#
# Technical debt
# TODO: Split this file into ::Negotiate, ::Geo (one class per provider) and
#	::Cache; most of the mocking pitfalls in the tests come from the
#	coupling.
# TODO: Replace the three geo sentinels and the two package sentinels
#	($_locale_object_db_ok, $_have_dvip) with one capability probe, cached
#	per process.
# TODO: Enforce privacy with Sub::Private once t/function.t and
#	t/extended_tests.t stop calling _-methods directly.
# TODO: Structured log events (a code plus fields) instead of English
#	strings, so applications can translate and filter them.
# TODO: t/integration.t takes about 15 seconds because of its ~45 child
#	processes; run them in parallel or reuse one child per combination.

# Gathering magic strings here makes behavioural changes one-edit operations.

Readonly my $CACHE_TTL_LONG      => '1 month';
Readonly my $CACHE_TTL_SHORT     => '1 hour';
Readonly my $CACHE_NS            => 'CGI::Lingua:';    # namespace prefix for every key
Readonly my $BROKEN_GEOIPFREE    => '45.128.139.41';  # https://github.com/bricas/geo-ipfree/issues/10
Readonly my $BAIDU_SUBNET        => '185.10.104.0/22';# RT-86809: Baidu misreports as EU
Readonly my $DEPRECATED_EN_UK    => 'en-uk';          # some browsers still send this
Readonly my $CANONICAL_EN_GB     => 'en-gb';
Readonly my $ACCEPT_LANG_MAX     => 256;              # max bytes we accept from the header
Readonly my $UA_MAX              => 512;              # max bytes we accept from HTTP_USER_AGENT
Readonly my $GEO_UNKNOWN         => -1;               # geo-module sentinel: not yet probed
Readonly my $GEO_ABSENT          =>  0;               # geo-module sentinel: unavailable
Readonly my $GEO_PRESENT         =>  1;               # geo-module sentinel: loaded OK

# Shapes of the values CGI::Lingua keeps in the cache.  Anything read back
# that does not match is treated as poisoned and discarded.  Language and
# country names from Locale::Language, Locale::Codes and Locale::Object use
# only these characters (e.g. "Cote D'Ivoire", "Modern Greek (1453-)",
# "Falkland Islands (The) [Malvinas]"); none of them use < > " & ; / =.
Readonly my $NAME_RE      => qr/^[A-Za-z][A-Za-z0-9 ,.:'()\[\]\-]{0,99}\z/a;	# ":" for "English (Unknown: zz)"
Readonly my $NAME_CODE_RE => qr/^[A-Za-z][A-Za-z0-9 ,.'()\[\]\-]{0,99}=[a-z]{2,3}\z/a;
Readonly my $LANG_CODE_RE => qr/^[a-z]{2,3}\z/a;
Readonly my $COUNTRY_RE   => qr/^(?:[a-z]{2}|Unknown)\z/a;

# The answer when a language or country cannot be worked out
Readonly my $UNKNOWN => 'Unknown';

# A country code as mod_geoip and Cloudflare send it.  Captures it.
Readonly my $HEADER_COUNTRY_RE => qr/^([A-Z]{2})\z/a;

# The region of a language tag: ISO 3166-1 alpha-2 ("gb"), a UN M.49 area
# ("419"), or an alpha-3 country code ("arg", which BCP 47 does not use but
# some programs send)
Readonly my $REGION_CODE_RE => qr/^(?:[a-z]{2,3}|[0-9]{3})\z/a;

# The UN M.49 areas that the IANA language subtag registry lists as regions
Readonly my %M49_REGIONS => (
	'001' => 'World',
	'002' => 'Africa',
	'003' => 'North America',
	'005' => 'South America',
	'009' => 'Oceania',
	'011' => 'Western Africa',
	'013' => 'Central America',
	'014' => 'Eastern Africa',
	'015' => 'Northern Africa',
	'017' => 'Middle Africa',
	'018' => 'Southern Africa',
	'019' => 'Americas',
	'021' => 'Northern America',
	'029' => 'Caribbean',
	'030' => 'Eastern Asia',
	'034' => 'Southern Asia',
	'035' => 'South-eastern Asia',
	'039' => 'Southern Europe',
	'053' => 'Australia and New Zealand',
	'054' => 'Melanesia',
	'057' => 'Micronesia',
	'061' => 'Polynesia',
	'142' => 'Asia',
	'143' => 'Central Asia',
	'145' => 'Western Asia',
	'150' => 'Europe',
	'151' => 'Eastern Europe',
	'154' => 'Northern Europe',
	'155' => 'Western Europe',
	'202' => 'Sub-Saharan Africa',
	'419' => 'Latin America and the Caribbean',
);

# A language list from HTTP_ACCEPT_LANGUAGE or a lang= parameter: the RFC 7231
# characters plus "*", spaces and tabs (never CR or LF), at most
# $ACCEPT_LANG_MAX bytes.  Captures the untainted value.
Readonly my $ACCEPT_LANG_RE => qr/^([A-Za-z0-9\-,;=.* \t]{1,$ACCEPT_LANG_MAX})\z/a;

# A locale from LC_ALL, LC_MESSAGES or LANG, as POSIX names them:
# language[_territory][.codeset][@modifier], e.g. "en_US.UTF-8",
# "sr_RS@latin", "C".  The characters only; captures the untainted value.
Readonly my $LOCALE_RE => qr/^([A-Za-z0-9_.\-@]{1,$ACCEPT_LANG_MAX})\z/a;

# The language tag a locale stands for: its language, and its territory if it
# has one ("en_US.UTF-8" is en-US).  A hyphen is taken too, for "LANG=en-US".
# "C", "POSIX" and other names that are not a language do not match.
Readonly my $LOCALE_TAG_RE => qr{
	\A
	([A-Za-z]{2,3})				# 1: the language
	(?: [_-] ([A-Za-z]{2} | [0-9]{3}) )?	# 2: the territory
	(?: \. [A-Za-z0-9_\-]++ )?		# a codeset: ".UTF-8"
	(?: \@ [A-Za-z0-9_\-]++ )?		# a modifier, such as "euro"
	\z
}ax;

# The locale variables, in the order POSIX consults them for the language of
# messages: the first that is set and not empty decides.
Readonly my @LOCALE_VARS => qw(LC_ALL LC_MESSAGES LANG);

# A supported-list entry: a language tag such as "en", "en-gb", "es-419" or
# "zh-Hant" (an underscore is accepted for "en_gb").  "english" is not one.
Readonly my $SUPPORTED_RE => qr{
	\A
	[A-Za-z]{2,3}+				# the language
	# Subtags.  Each starts with its separator, so there is only one way to
	# divide a string and nothing to backtrack over: possessive is safe
	(?: [-_] [A-Za-z0-9]{2,8}+ )*+
	\z
}ax;

# An IP address as accepted from REMOTE_ADDR, before Data::Validate::IP checks
# it properly: dotted quad, or IPv6 including ::ffff:a.b.c.d.  Captures it.
Readonly my $IP_SHAPE_RE => qr{
	\A
	(					# 1: the whole address
		\d{1,3} \. \d{1,3} \. \d{1,3} \. \d{1,3}	# IPv4
	|
		[0-9a-fA-F:]{2,39}			# IPv6, in groups only
	|
		# IPv6 ending in a dotted quad.  Not possessive: the first part
		# must give back the ":" that comes before the quad
		[0-9a-fA-F:]{2,30} : (?: \d{1,3} \. ){3} \d{1,3}
	)
	\z
}ax;

# The weight of an Accept-Language entry: where it starts, and what RFC 7231
# allows after it (0 to 1, at most three decimals).  Both are read only by
# _parse_weight(), except that $WEIGHT_RE also says whether there is one.
Readonly my $WEIGHT_RE => qr/;\s*+q\s*+=/i;
Readonly my $QVALUE_RE => qr{
	\A
	(?:
		0 (?: \. [0-9]{0,3}+ )?+	# 0 to 0.999
	|
		1 (?: \. 0{0,3}+ )?+		# 1
	)
	\z
}x;

# A dotted quad, its four numbers captured; their range is checked by the caller
Readonly my $QUAD_RE => qr/\A(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})\z/a;

# An IPv6 address has eight 16-bit groups of one to four hex digits (_is_ipv6)
Readonly my $IPV6_GROUPS => 8;
Readonly my $IPV6_GROUP_RE => qr/^[0-9A-Fa-f]{1,4}\z/;

# Fields that DESTROY saves and new() restores, with the shape each must have
# time_zone(): IANA zone names (e.g. "America/New_York", "Etc/GMT+8", "UTC")
Readonly my $ZONE_RE       => qr/^[A-Za-z][A-Za-z0-9_+\-\/]{0,50}\z/a;
Readonly my $ZONE_FILE_MAX => 256;	# bytes read from $ZONE_FILE; a zone name is far shorter

# File holding the system time zone, read by time_zone() when there is no
# REMOTE_ADDR.  A package variable (not Readonly) so tests can point it at a
# hostile file with "local $CGI::Lingua::ZONE_FILE = ...".
our $ZONE_FILE = '/etc/timezone';

# Where _load_geoip() looks for the legacy MaxMind GeoIP.dat used by Geo::IP;
# the first readable regular file wins.  A package variable so a test or a
# site can point it elsewhere ("local @CGI::Lingua::GEOIP_DAT = ...").
our @GEOIP_DAT = (
	(($^O eq 'MSWin32') ? ('c:/GeoIP/GeoIP.dat') : ()),
	'/usr/share/GeoIP/GeoIP.dat',
	'/usr/local/share/GeoIP/GeoIP.dat',
);

# Where _load_mmdb() looks for a MaxMind GeoIP2 / GeoLite2 database (.mmdb).
# Unlike GeoIP.dat these are still updated, so country() and time_zone() try
# one first.  City databases come first because they also hold the time zone.
# /var/lib/GeoIP is where geoipupdate writes on Debian and Ubuntu.  A package
# variable so a test or a site can point it elsewhere.
our @GEOIP2_MMDB = map {
	my $dir = $_;
	map { "$dir/$_.mmdb" } qw(GeoIP2-City GeoLite2-City GeoIP2-Country GeoLite2-Country)
} (($^O eq 'MSWin32') ? ('c:/GeoIP') : ()), '/var/lib/GeoIP', '/usr/share/GeoIP', '/usr/local/share/GeoIP';

# Modules that can read a .mmdb file, in order of preference.  Both have
# new(file => ...) and record_for_address($ip), returning the same hashes.
# IP::Geolocation::MMDB wraps the libmaxminddb C library; MaxMind::DB::Reader
# is the pure-Perl reader that GeoIP2::Database::Reader is built on.
Readonly my @MMDB_READERS => ('IP::Geolocation::MMDB', 'MaxMind::DB::Reader');

# The web services country() can ask, by the name given in geo_providers.  Each
# answers {ip} with a JSON object holding the country code in "field".
Readonly my %GEO_PROVIDERS => (
	'country.is' => { url => 'https://api.country.is/{ip}', field => 'country' },
);
Readonly my @DEFAULT_GEO_PROVIDERS => ('country.is');

# The same for time_zone().  "throttle" is the fewest seconds between two
# requests from one process: ip-api.com's free service allows 45 a minute and
# country.is 10 a second.  A dot in "field" steps into a nested object.
Readonly my %TZ_PROVIDERS => (
	'ip-api.com' => { url => 'http://ip-api.com/json/{ip}', field => 'timezone', throttle => 60 / 45 },
	'country.is' => { url => 'https://api.country.is/{ip}?fields=location', field => 'location.time_zone', throttle => 0.1 },
);
# HTTPS by default: ip-api.com's free service is plain HTTP only, so it is asked
# only when named, or with ip_api_key (which makes it HTTPS)
Readonly my @DEFAULT_TZ_PROVIDERS => ('country.is');
Readonly my @KEYED_TZ_PROVIDERS   => ('ip-api.com');

# What ip_api_key turns 'ip-api.com' into: HTTPS, and no request limit
Readonly my $IP_API_PRO_URL => 'https://pro.ip-api.com/json/{ip}?key=';
Readonly my $PRO_KEY_RE     => qr/^[A-Za-z0-9_\-]{1,128}\z/a;

# A caller's own provider: an http(s) URL with {ip} after the host.  Captures
# the host, which names the provider in messages (the rest may hold an API key).
Readonly my $PROVIDER_URL_RE   => qr{
	\A
	https?+ ://
	([A-Za-z0-9.\-\[\]:]++)		# 1: the host, with any port
	/
	[^\s\{\}]*+				# no brace here, so this stops at the placeholder
	\{ip\}
	[^\s\{\}]*+
	\z
}ax;
Readonly my $PROVIDER_FIELD_RE => qr/\A[A-Za-z0-9_\-]{1,64}+(?:\.[A-Za-z0-9_\-]{1,64}+){0,3}+\z/a;

# A language range that lookup can truncate ("zh-Hant-CN-x-private"), a
# Content-Language value, and the field names a Vary header may hold
Readonly my $RANGE_RE            => qr/\A[A-Za-z]{1,8}+(?:[-_][A-Za-z0-9]{1,8}+)*+\z/a;
Readonly my $HEADER_TAG_RE       => qr/[A-Za-z]{1,8}+(?:-[A-Za-z0-9]{1,8}+)*+/a;
Readonly my $CONTENT_LANGUAGE_RE => qr{
	\A
	$HEADER_TAG_RE					# the first tag
	(?: [ \t]*+ , [ \t]*+ $HEADER_TAG_RE )*+	# then any more, after commas
	\z
}ax;
Readonly my $VARY_RE             => qr/^[A-Za-z0-9\-_*, \t]{0,1024}\z/a;
Readonly my $VARY_FIELD          => 'Accept-Language';

# Everything about the request that CGI::Lingua reads from the environment.
# from_env() copies these, and only these, so add any new one here.
Readonly my @REQUEST_KEYS => (
	qw(GEOIP_COUNTRY_CODE HTTP_ACCEPT_LANGUAGE HTTP_CF_IPCOUNTRY HTTP_USER_AGENT REMOTE_ADDR),
	@LOCALE_VARS,
);

# Seconds a web service may keep us waiting; LWP's own default is 180
Readonly my $DEFAULT_TIMEOUT => 10;
Readonly my $TIMEOUT_RE      => qr/^(\d{1,5}(?:\.\d{1,3})?|\.\d{1,3})\z/a;

# Back-off after a service says we have asked too often: how long to stay away
# when it does not say, and the longest we ever will (a hostile header or cache
# entry must not switch look-ups off for good)
Readonly my $HTTP_TOO_MANY   => 429;
Readonly my $HTTP_NOT_FOUND  => 404;
Readonly my $BACKOFF_DEFAULT => 60;
Readonly my $BACKOFF_MAX     => 3600;
Readonly my $SECONDS_RE      => qr/^(\d{1,12})\z/a;

# When each service may be asked again, by host.  A package variable so that
# tests can "local" it.
our %BACKOFF_UNTIL;

# The one user agent for time_zone(): LWP::UserAgent::Throttled remembers when
# it last asked each host, so it must outlive the CGI::Lingua objects
my $_throttled_ua;

Readonly my $BAD_CACHE_MSG => 'Ignoring cache: it must be an object with get() and set() methods';

Readonly my %RESTORABLE => (
	_slanguage               => $NAME_RE,
	_rlanguage               => $NAME_RE,
	_sublanguage             => $NAME_RE,
	_slanguage_code_alpha2   => $LANG_CODE_RE,
	_sublanguage_code_alpha2 => $LANG_CODE_RE,
	_sublanguage_code        => $REGION_CODE_RE,
	_country                 => $COUNTRY_RE,
);

# The %RESTORABLE fields that are worked out together: DESTROY adds a group to a
# cache entry as a whole, so that an entry never mixes two negotiations.  The
# first field of each says whether the group has been worked out.
Readonly my @LANGUAGE_FIELDS => qw(
	_slanguage _rlanguage _sublanguage
	_slanguage_code_alpha2 _sublanguage_code_alpha2 _sublanguage_code
);
Readonly my @COUNTRY_FIELDS => qw(_country);

# Package-level sentinel for Locale::Object's SQLite database.  undef = not yet
# probed; 0 = database absent (Windows installers often omit it); 1 = available.
# Package-level (not per-object) because the database either exists on the
# filesystem or it doesn't -- there is no per-request variability.
my $_locale_object_db_ok;

# An error that will not go away: the database file, or a module needed to read
# it (Locale::Object, DBD::SQLite), is not installed
Readonly my $NO_DATABASE_RE => qr/database was not in|Can't locate /;

# Package-level sentinel for Data::Validate::IP / NetAddr::IP availability.
# NetAddr::IP::UtilPP fails to build on Windows (mask4to6 bad-argument error),
# which cascades to Data::Validate::IP.  undef = not yet probed; 0 = broken;
# 1 = available.  On first country() call we try to load the module and, if it
# fails, install pure-Perl aliases for the four functions we use.
my $_have_dvip;

# Short-name overrides used when Locale::Object's database is absent and we
# fall back to Locale::Codes::Country.  Locale::Codes carries full ISO official
# names (e.g. "United Kingdom of Great Britain and Northern Ireland") while
# Locale::Object returns the common short form ("United Kingdom").  Only
# entries that differ are listed; everything else comes from Locale::Codes.
my %COUNTRY_SHORT_NAMES = (
	bo => 'Bolivia',
	cd => 'Democratic Republic of the Congo',
	fk => 'Falkland Islands',
	fm => 'Micronesia',
	gb => 'United Kingdom',
	ir => 'Iran',
	kp => 'North Korea',
	kr => 'South Korea',
	md => 'Moldova',
	nl => 'Netherlands',
	ps => 'Palestine',
	tw => 'Taiwan',
	tz => 'Tanzania',
	us => 'United States',
	ve => 'Venezuela',
);

# Scripts written from right to left (ISO 15924)
Readonly my %RTL_SCRIPTS => map { $_ => 1 } qw(Adlm Arab Hebr Mand Nkoo Rohg Samr Syrc Thaa Yezi);

# The script a language is usually written in, after CLDR's "likely subtags".
# Languages not listed use Latn.  Kurdish (ku) is Arab here although much of it
# is written in Latn, as is_rtl() has always said it is right to left.
Readonly my %LANGUAGE_SCRIPTS => (
	(map { $_ => 'Arab' } qw(ar ckb fa ks ku prs ps sd ug ur)),
	(map { $_ => 'Cyrl' } qw(ba be bg ce cv kk ky mk mn os ru sr tg tt uk)),
	(map { $_ => 'Deva' } qw(hi kok mai mr ne sa)),
	(map { $_ => 'Ethi' } qw(am ti)),
	(map { $_ => 'Beng' } qw(as bn)),
	(map { $_ => 'Tibt' } qw(bo dz)),
	(map { $_ => 'Hebr' } qw(he iw ji yi)),
	dv => 'Thaa', el => 'Grek', gu => 'Gujr', hy => 'Armn', ja => 'Jpan',
	ka => 'Geor', km => 'Khmr', kn => 'Knda', ko => 'Kore', lo => 'Laoo',
	ml => 'Mlym', my => 'Mymr', nqo => 'Nkoo', or => 'Orya', pa => 'Guru',
	si => 'Sinh', syr => 'Syrc', ta => 'Taml', te => 'Telu', th => 'Thai',
	yue => 'Hant', zh => 'Hans',
);

# Where a language is usually written in another script
Readonly my %REGION_SCRIPTS => (
	'az-IR' => 'Arab', 'az-RU' => 'Cyrl', 'ha-SD' => 'Arab', 'kk-CN' => 'Arab',
	'ku-SY' => 'Latn', 'ku-TR' => 'Latn', 'ky-CN' => 'Arab', 'mn-CN' => 'Mong',
	'pa-PK' => 'Arab', 'sd-IN' => 'Deva', 'sr-ME' => 'Latn', 'sr-RO' => 'Latn',
	'sr-TR' => 'Latn', 'tg-PK' => 'Arab', 'ug-KZ' => 'Cyrl', 'ug-MN' => 'Cyrl',
	'uz-AF' => 'Arab', 'yue-CN' => 'Hans', 'zh-HK' => 'Hant', 'zh-MO' => 'Hant',
	'zh-TW' => 'Hant',
);

# The script named by a POSIX locale's modifier, as in "sr_RS@latin"
Readonly my %LOCALE_MODIFIER_SCRIPTS => (
	cyrillic => 'Cyrl', devanagari => 'Deva', latin => 'Latn',
);

=head1 NAME

CGI::Lingua - Create a multilingual web page

=head1 VERSION

Version 0.89

=cut

=head1 SYNOPSIS

Your website tells CGI::Lingua which languages it can show.
CGI::Lingua looks at what the visitor's web browser asks for,
and tells your website which of its languages to use.

=head2 Pick a language for the page

    use CGI::Lingua;

    # The site has pages in English and French
    my $l = CGI::Lingua->new(supported => ['en', 'fr']);

    my $language = $l->language();    # 'English', 'French' or 'Unknown'
    if($language eq 'English') {
        print "<p>Hello</p>\n";
    } elsif($language eq 'French') {
        print "<p>Bonjour</p>\n";
    } else {
        # The visitor wants a language that the site does not have
        my $wanted = $l->requested_language();    # e.g. 'German'
        print "<p>Sorry, this page is not available in $wanted.</p>\n";
    }

=head2 Use the short code to choose a file or template

    my $l = CGI::Lingua->new(supported => ['en-gb', 'en-us', 'fr']);

    my $code    = $l->language_code_alpha2() // 'en';    # 'en' or 'fr'
    my $variant = $l->sublanguage_code_alpha2();         # 'gb', 'us' or undef
    my $template = defined($variant) ? "$code-$variant.tmpl" : "$code.tmpl";

=head2 Show different content for different countries

    my $l = CGI::Lingua->new(supported => ['en']);

    my $country = $l->country() // '';    # e.g. 'us', 'ca', 'gb'
    if($country eq 'us') {
        print "Call us on 1-800-555-0100\n";
    } elsif($country eq 'ca') {
        print "Call us on 1-888-555-0100\n";
    } else {
        print "Email us at help\@example.com\n";
    }

=head2 Make it faster with a cache

Finding the country of an IP address can be slow.
Give CGI::Lingua a L<CHI> cache so that the work is only done once
for each visitor.

    use CHI;
    use CGI::Lingua;

    my $cache = CHI->new(
        driver    => 'File',
        root_dir  => '/var/cache/myapp',
        namespace => 'CGI::Lingua',
    );
    my $l = CGI::Lingua->new(supported => ['en', 'fr'], cache => $cache);

=head2 Let the visitor choose with a "lang" parameter

If you pass a L<CGI::Info> object, a C<lang=fr> parameter in the URL
is used before the browser's settings.

    use CGI::Info;
    use CGI::Lingua;

    my $info = CGI::Info->new();
    my $l = CGI::Lingua->new(supported => ['en', 'fr', 'de'], info => $info);
    print $l->language();    # 'German' for https://example.com/page?lang=de

=head2 Set the HTML "lang" and "dir" attributes

    my $l = CGI::Lingua->new(supported => ['en', 'ar', 'he']);
    my $code = $l->language_code_alpha2() // 'en';
    printf qq{<html lang="%s" dir="%s">\n}, $code, $l->text_direction();
    # <html lang="ar" dir="rtl"> for an Arabic-speaking visitor

=head2 Choose the right plural form

    my $l = CGI::Lingua->new(supported => ['en', 'ru']);
    my %messages = (
        one  => '%d file',
        few  => '%d files (few)',
        many => '%d files (many)',
        other => '%d files',
    );
    my $n = 3;
    printf $messages{$l->plural_category($n)} . "\n", $n;

=head2 Load a translation file

    # Looks for /var/www/i18n/en-gb.json, then /var/www/i18n/en.json
    my $l = CGI::Lingua->new(supported => ['en-gb', 'en', 'fr']);
    if(my $file = $l->translation_file('/var/www/i18n')) {
        # read and use $file
    }

=head2 Guess the visitor's time zone and locale

    my $l = CGI::Lingua->new(supported => ['en']);
    my $tz = $l->time_zone() // 'UTC';     # e.g. 'America/New_York'
    if(my $locale = $l->locale()) {         # a Locale::Object::Country
        print 'Currency: ', $locale->currency()->code(), "\n";
    }

=head2 Do not guess from the IP address

    # Only use what the browser asks for; never look up the IP address
    my $l = CGI::Lingua->new(supported => ['en', 'fr'], dont_use_ip => 1);

=head1 DESCRIPTION

This section explains, in simple steps, how CGI::Lingua finds the answer.

=head2 Finding the language

When you first call a language method (for example L</language>),
CGI::Lingua looks for the visitor's language in this order:

=over 4

=item 1. The C<lang> parameter of the L<CGI::Info> object, if you gave one
to L</new> with C<info>.

=item 2. The C<HTTP_ACCEPT_LANGUAGE> environment variable.
The web server sets this from the browser's C<Accept-Language> header,
for example C<fr-CA,fr;q=0.9,en;q=0.8>.
Languages with a higher C<q> value are tried first.
A language with C<q=0> means "not acceptable" (RFC 7231) and is never chosen.
Nor is one whose C<q> is not a number from 0 to 1 with at most three decimal
places, as RFC 7231 requires (C<q=2>, C<q=.5>, or anything after the number,
such as a second C<q>). The C<q> itself may be in either case.
Some browsers still send the old tag C<en-uk>; it is treated as C<en-gb>
(the code for the United Kingdom is C<gb>), with a warning.

=item 3. The locale: C<LC_ALL>, then C<LC_MESSAGES>, then C<LANG>.
This is used when you run the program on the command line,
for example C<LANG=fr_FR.UTF-8>.
As in POSIX, the first of these that is set and not empty decides, so
C<LC_ALL=C> means no language even when C<LANG> names one.
The locale is read as the language tag it stands for:
C<en_US.UTF-8> is C<en-US> (English, United States) and C<de_DE@euro> is
C<de-DE>; C<C> and C<POSIX> name no language.
Before 0.88 the locale was passed on as it was written, and C<en_US.UTF-8>
matched no language.

=item 4. The visitor's country (see below).
CGI::Lingua uses the official language of that country.
This step is skipped when you give C<dont_use_ip> to L</new>.

=back

It then compares the answer with your C<supported> list.
If a visitor asks for C<en-us> and you only support C<en-gb>,
CGI::Lingua still chooses English, because the base language is the same.
If nothing matches, L</language> returns the string C<'Unknown'>.

=head2 Finding the country

L</country> tries these sources in order, and stops at the first answer:

=over 4

=item 1. C<GEOIP_COUNTRY_CODE> (set by Apache's mod_geoip).

=item 2. C<HTTP_CF_IPCOUNTRY> (set by Cloudflare).

=item 3. A local database: a MaxMind GeoIP2 or GeoLite2 database (see
L</@CGI::Lingua::GEOIP2_MMDB>), then L<IP::Country>, then L<Geo::IP>, then
L<Geo::IPfree>, if they are installed.

=item 4. The web services in C<geo_providers> (by default L<https://country.is/>);
see L</new>.

=item 5. A Whois look-up (L<Net::Whois::IP>, then L<Net::Whois::IANA>).

=back

Steps 3 to 5 use the visitor's IP address from C<REMOTE_ADDR>.
Private addresses (such as C<192.168.1.1>) and loopback addresses
(such as C<127.0.0.1>) have no country, so the answer is C<undef>.

=head2 Remembering answers

Each object remembers its answers, so a second call to the same method is fast.
If you give a C<cache> to L</new>, answers are also stored in the cache when the
object is destroyed. The next object created for the same IP address, the same
requested language and the same C<supported> list starts with those answers.
An object adds the answers that the cache does not have yet (for example the
language, where only the country was saved) and does not change the others.

=head1 SUBROUTINES/METHODS

=head2 new

Creates a CGI::Lingua object.

You must tell it which languages your website supports, with C<supported>.
Each language is a short code, such as C<'en'> (English),
C<'fr'> (French) or C<'en-gb'> (British English).

You can give the arguments as a list, as a hash reference,
as a single array reference (the supported list), or as a single string
(one supported language):

    CGI::Lingua->new(supported => ['en', 'fr']);
    CGI::Lingua->new({ supported => ['en', 'fr'] });
    CGI::Lingua->new(['en', 'fr']);
    CGI::Lingua->new('en');

The arguments are:

=over 4

=item * C<supported> (required)

The languages your website supports: one short code (a string of 2 to 5
characters) or a reference to an array of language tags.
C<supported_languages> is another name for the same argument.

Each entry in the array must look like a language tag: two or three letters,
optionally followed by subtags, such as C<'en'>, C<'en-gb'>, C<'en_gb'>,
C<'es-419'> or C<'zh-Hant'>. Other entries (C<undef>, references, C<''>, or
words such as C<'english'>) could never match, so they are dropped with the
warning C<"Ignoring '...' in the supported list: not a language code">.
An empty list is allowed; L</language> then always returns C<'Unknown'>.

=item * C<cache> (optional)

An object with C<get()>, C<set()> and C<remove()> methods, such as a L<CHI> object.
CGI::Lingua stores its answers here so that later requests are faster.
If a call to the cache dies (for example a full disc, an unreachable server,
or a L<CHI> object created with C<< on_get_error =E<gt> 'die' >>), CGI::Lingua
warns C<"Cache get failed: ..."> (or C<set> / C<remove>) and carries on as if
the value was not cached. Any method that uses the cache can give this warning.

Everything read back from the cache is checked before it is used, because a
cache can be shared with, or written by, other programs. A value that does not
have the shape CGI::Lingua stores (for example C<< gb<script> >> as a country, or
a hash where a language name should be) is removed and warned about with
C<"Discarding malformed cache entry for ...">, and the answer is worked out
again. So is an entry whose language fields contradict each other, such as a
language code with the language C<'Unknown'>.

=item * C<config_file> (optional)

The path to a configuration file. It is read by L<Object::Configure>.
Values in this file B<replace> the arguments that you give to C<new()>
(see L</COMMON PITFALLS>).

=item * C<logger> (optional)

Where to send messages. This can be an object with C<warn()>, C<info()> and
C<error()> methods, or any value that L<Object::Configure> accepts
(for example an array reference, which collects the messages).
It is always changed into a L<Log::Abstraction> object.
Without a logger, warnings go to L<Carp>.

=item * C<info> (optional)

A L<CGI::Info> object (or any object with a C<lang()> method).
A C<lang> parameter in the request is then used before the browser's
settings. The parameter comes from the visitor, so it is checked like the
C<Accept-Language> header (see L</ENCODING>); a value that fails is ignored with
the warning C<"lang parameter contains invalid characters; ignoring">.

=item * C<dont_use_ip> (optional, default false)

When true, CGI::Lingua never guesses the language from the visitor's
IP address.

=item * C<geo_providers> (optional)

The web services that L</country> asks, in order, when no local database
answers. Each entry is one of:

=over 4

=item * C<'country.is'>, the built-in client for the service at
L<https://country.is/>, which is
free, over HTTPS, with no API key and no quota, but limited to 10 requests
a second from your server.

=item * A hash reference C<< { url => ..., field => ... } >> for any other
service that answers with a JSON object. C<url> is an C<http> or C<https> URL
in which C<{ip}>, somewhere after the host name, stands for the visitor's
address. C<field> is the name of the member holding the two-letter
country code; use dots to reach into nested objects (C<'location.country'>).

=back

The default is C<['country.is']>. A single name may be given without the
array. An empty list means that no web service is asked; a Whois look-up is
still made. An entry that is neither of the above is dropped with a warning.

B<Privacy:> each service in the list is sent the visitor's IP address.

    CGI::Lingua->new(supported => ['en'], geo_providers => []);	# none
    CGI::Lingua->new(supported => ['en'], geo_providers => [
        { url => 'http://localhost:8080/{ip}', field => 'country' },	# self-hosted
        'country.is',
    ]);

=item * C<timezone_providers> (optional)

The web services that L</time_zone> asks, in order, when no local database
answers. The entries are as for C<geo_providers>, with C<field> naming the
member that holds the IANA time zone name. The built-in names are:

=over 4

=item * C<'country.is'> (the default): free, over HTTPS, at most 10 requests a
second.

=item * C<'ip-api.com'>: free for non-commercial use, plain HTTP, at most 45
requests a minute. It is asked only if you name it, or give C<ip_api_key>,
which makes it HTTPS.

=back

An empty list means that no web service is asked.
B<Privacy:> each service in the list is sent the visitor's IP address.

=item * C<ip_api_key> (optional)

Your key for the paid service of L<https://ip-api.com/>. C<'ip-api.com'> in
C<timezone_providers> is then asked over HTTPS (at C<pro.ip-api.com>), with
no request limit. It may hold letters, digits, C<-> and C<_>. When you give a
key and no C<timezone_providers>, the list is C<['ip-api.com']>.

=item * C<timeout> (optional, default 10)

The number of seconds, which may be a fraction, that a web service in
C<geo_providers> or C<timezone_providers> may keep CGI::Lingua waiting before
it gives up and tries the next source. It is the time without any answer, as
for L<LWP::UserAgent/timeout>, not a limit on the whole request.

Like the other arguments it can be set by L<Object::Configure>, which
B<replaces> the value given to C<new()>: with a config file, or with the
environment variable C<CGI__Lingua__timeout>. A value that is not a positive
number is ignored with a warning.

It does not apply to Whois look-ups: L<Net::Whois::IP> and
L<Net::Whois::IANA> use their own timeouts.

=item * C<syslog> (optional)

Passed on to the logging configuration.

=item * C<debug> (optional, default false)

When true, L<I18N::AcceptLanguage> prints debug information.

=back

If you call C<new()> on an existing object, you get a copy of that object.
The arguments you give, if any, replace the values in the copy. A bad C<info>
or C<cache> is treated as it is for a new object, except that a copy given a bad
C<cache> keeps the original's.

Arguments whose names start C<_> are ignored, wherever they come from: they
are the object's own state.

A C<supported> list or a C<logger> given to a copy is treated exactly as one
given to a new object, with the same messages. For the list:

    Premise 1:  the object relies on C<supported> being a list of language tags.
    Premise 2:  a copy is an object.
    Conclusion: a copy's list must be checked too.

The copy also keeps any answers that the original has already worked out
(see L</COMMON PITFALLS>).

=head3 API SPECIFICATION

=head4 Input

    {
        supported           => { type => 'string|arrayref', optional => 0 },
        supported_languages => { type => 'string|arrayref', optional => 1 },
        cache               => { type => 'object', can => ['get', 'set'], optional => 1 },
        config_file         => { type => 'string', optional => 1 },
        logger              => { type => 'object|arrayref|hashref|string', optional => 1 },
        info                => { type => 'object', can => 'lang', optional => 1 },
        dont_use_ip         => { type => 'boolean', optional => 1 },
        geo_providers       => { type => 'string|arrayref', optional => 1 },
        timezone_providers  => { type => 'string|arrayref', optional => 1 },
        ip_api_key          => { type => 'string', optional => 1 },
        timeout             => { type => 'number', optional => 1 },
        syslog              => { type => 'boolean|hashref', optional => 1 },
        debug               => { type => 'boolean', optional => 1 },
    }

You must give C<supported> or its other name C<supported_languages>.
A string must be 2 to 5 characters long.

=head4 Output

    {
        type => 'object',
        isa  => 'CGI::Lingua',
    }

=head4 Domains

The limits of each argument. Text outside ASCII is never a valid language
tag, number or key.

    Input               Valid                         Invalid and the result
    ------------------  ----------------------------  --------------------------------------
    supported (string)  2 to 5 characters             undef, "", 0: croak "You must give..."
                                                      1 or 6+: croak "...short code"
    supported (array)   any number of entries,        other references: croak
                        including none
    each entry          2 or 3 letters, then subtags  dropped with a warning
                        of 2 to 8 letters or digits,
                        joined by - or _
    timeout             above 0; at most 5 digits     0, negative, 100000, .0001,
                        and 3 decimals                1e3: warning, 10 is used
                        (.001 to 99999.999)
    ip_api_key          undef, "", or 1 to 128 of     129 or more, anything else:
                        A-Z a-z 0-9 _ -               croak
    provider url        http or https, {ip} after     entry dropped with a warning
                        the host
    provider field      1 to 4 parts joined by ".",   entry dropped with a warning
                        each 1 to 64 of A-Z a-z
                        0-9 _ -
    info                object with lang() or         croak
                        AUTOLOAD
    cache               object with get() and set()   ignored with a warning

=head3 EXAMPLE

    # The most common form: a list of supported codes
    my $l = CGI::Lingua->new(supported => ['en', 'fr', 'de']);

    # One supported language
    my $l = CGI::Lingua->new(supported => 'en');

    # With a cache, a logger and a CGI::Info object
    use CHI;
    use CGI::Info;
    my $l = CGI::Lingua->new({
        supported => ['en', 'fr'],
        cache     => CHI->new(driver => 'File', root_dir => '/var/cache/myapp'),
        logger    => \my @messages,
        info      => CGI::Info->new(),
    });

=head3 MESSAGES

C<new()> dies (with L<Carp/croak>) with one of these messages:

    "You must give a list of supported languages"
        - supported is missing, undef, 0 or the empty string
    "List of supported languages must be an array ref"
        - supported is a reference, but not to an array
    "Supported languages must be the short code"
        - supported is a string shorter than 2 or longer than 5 characters
    "Logger must be a blessed object with warn/info/error methods"
        - logger is an object that is missing one of these methods
    "CGI::Lingua use ->new() not ::new() to instantiate"
        - new() was called as a function, with arguments
    "info must be an object with a lang() method"
        - info is not an object, or has neither lang() nor AUTOLOAD
    "geo_providers must be an array ref or a provider name"
        - geo_providers is a reference, but not to an array
    "timezone_providers must be an array ref or a provider name"
        - timezone_providers is a reference, but not to an array
    "ip_api_key contains invalid characters"
        - ip_api_key is not a string of letters, digits, - and _

It warns, and carries on, with:

    "Ignoring cache: it must be an object with get() and set() methods"
        - cache is not an object, or is missing one of them
    "Ignoring '...' in the supported list: not a language code"
        - an entry of the supported list is not a language tag
    "Cache get failed: ..."
        - the cache died while looking up saved answers
    "Discarding malformed cache entry for ..."
        - the saved answers were not in the shape CGI::Lingua writes, or
          contradicted each other
    "Ignoring ... in geo_providers: not a known provider or a { url, field } hash"
        - an entry of geo_providers cannot be used
    "Ignoring ... in timezone_providers: not a known provider or a { url, field } hash"
        - an entry of timezone_providers cannot be used
    "Ignoring timeout '...': not a positive number of seconds; using 10"
        - timeout, from new() or Object::Configure, is not usable

=head3 PSEUDOCODE

    1. Read the arguments with Params::Get
    2. If called on an object, return a copy with the new arguments on top,
       checking any logger as in step 3 and any supported list as in step 5
    3. If logger is an object, check that it has warn, info and error
    4. Merge in config_file and environment settings with Object::Configure
    5. Check supported (required; string of 2-5 characters, or an arrayref)
    6. If there is a cache and REMOTE_ADDR is set, try to load saved answers
       from the cache (JSON); if found, return them as an object
    7. Otherwise return a new object with no answers yet

=cut

# Major premise: A cache is used only through get() and set().
# Minor premise: Anything a caller passed as cache.
# Impossible: True for an object lacking either.
sub _is_cache
{
	my $cache = shift;

	return Scalar::Util::blessed($cache) && $cache->can('get') && $cache->can('set');
}

# info is asked for lang() on every request.  CGI::Info provides lang() through
# AUTOLOAD, so can('lang') alone is not enough of a test.
# Major premise: A usable info object answers lang().
# Minor premise: None, or anything a caller passed as info.
# Impossible: Returning for a defined value that cannot be asked.
sub _check_info
{
	my $info = shift;

	return unless(defined($info));
	return if(Scalar::Util::blessed($info) && ($info->can('lang') || $info->can('AUTOLOAD')));
	Carp::croak('info must be an object with a lang() method');
}

# Major premise: An object always holds a checked list of supported
#	languages.
# Minor premise: Arguments from the caller, a config file or the
#	environment; a class or an object.
# Impossible: An object with no list, a logger without warn/info/error, an
#	info object that cannot be asked for lang().
sub new
{
	my $class = shift;
	# A copy needs no arguments; get_params() would croak without any
	my $params = (ref($class) && !@_) ? {} : Params::Get::get_params('supported', @_);

	# Handle ::new() misuse
	if(!defined($class)) {
		# get_params() has croaked or returned a hash reference.
		# Object::Configure has not run yet, so the logger may still be in
		# one of its raw forms (arrayref, hashref, file name)
		my $logger = $params->{'logger'};
		if(Scalar::Util::blessed($logger) && $logger->can('error')) {
			$logger->error(__PACKAGE__ . ' use ->new() not ::new() to instantiate');
		}
		Carp::croak(__PACKAGE__ . ' use ->new() not ::new() to instantiate');
	} elsif(ref($class)) {
		# Clone: overlay new params onto existing object state
		# Premise: keys starting "_" are the object's state.  Conclusion:
		# a caller may not set them.
		$params = { map { $_ => $params->{$_} } grep { !/\A_/ } keys %{$params} };

		# A copy's logger is checked, and built from its raw forms, as a
		# new object's is; first, so that it hears of the other arguments
		if(defined(my $logger = $params->{'logger'})) {
			_check_logger($logger);
			if(!Scalar::Util::blessed($logger)) {
				local ($@, $!);
				my $built = Object::Configure::configure(ref($class), { logger => $logger });
				$params = { %{$params}, logger => $built->{'logger'} };	# the hash may be the caller's
			}
		}

		# A copy's list obeys the same invariant as a new object's
		$params->{'supported'} ||= $params->{'supported_languages'} if($params->{'supported_languages'});
		if(defined($params->{'supported'})) {
			$params->{_supported} = _check_supported($params->{'supported'}, $params->{'logger'} || $class->{'logger'});
		}
		if(defined($params->{'geo_providers'})) {
			$params->{_geo_providers} = _check_geo_providers($params->{'geo_providers'}, $params->{'logger'} || $class->{'logger'});
		}
		if(defined($params->{'timezone_providers'})) {
			$params->{_timezone_providers} = _check_timezone_providers($params->{'timezone_providers'}, $params->{'logger'} || $class->{'logger'});
		}
		_check_ip_api_key($params->{'ip_api_key'});
		# A key given to a copy that named no services selects ip-api.com
		if($params->{'ip_api_key'} && !defined($params->{'timezone_providers'}) && !defined($class->{'timezone_providers'})) {
			$params->{_timezone_providers} = _check_timezone_providers(_keyed_tz_providers($params->{'ip_api_key'}));
		}
		if(defined($params->{'timeout'})) {
			$params->{'timeout'} = _check_timeout($params->{'timeout'}, $params->{'logger'} || $class->{'logger'});
		}
		_check_info($params->{'info'});
		if(defined($params->{'cache'}) && !_is_cache($params->{'cache'})) {
			_notify($params->{'logger'} || $class->{'logger'}, $BAD_CACHE_MSG);
			delete $params->{'cache'};	# keep the original's
		}
		# Premise: some arguments are held under a private name.
		# Conclusion: a copy must store them there, or they do nothing.
		foreach my $name (qw(cache info syslog)) {
			$params->{"_$name"} = $params->{$name} if(defined($params->{$name}));
		}
		foreach my $name (qw(dont_use_ip debug)) {
			$params->{"_$name"} = $params->{$name} || 0 if(exists($params->{$name}));
		}
		return bless { %{$class}, %{$params} }, ref($class);
	}

	# Validate blessed logger objects before Object::Configure runs.
	# Non-blessed values (arrayrefs, hashrefs) are valid config forms that
	# Object::Configure knows how to convert into a Log::Abstraction instance.
	_check_logger($params->{'logger'});

	# from_env()'s environment is not configuration: keep it away from
	# Object::Configure
	my $env;
	if(exists($params->{'_env'})) {
		$params = { %{$params} };
		$env = delete $params->{'_env'};
	}

	# A cache without get() and set() is no use.  Drop it here: Object::Configure
	# 0.27 croaks on one, and a caller's mistake must not take down the request.
	my $bad_cache = defined($params->{'cache'}) && !_is_cache($params->{'cache'});
	if($bad_cache) {
		$params = { %{$params} };	# the hash may be the caller's
		delete $params->{'cache'};
	}

	# Object::Configure runs evals and file tests; keep them off the caller's $@ and $!
	$params = do { local ($@, $!); Object::Configure::configure($class, $params) };

	# Said only now, so that it goes to the logger Object::Configure built
	if($bad_cache) {
		_notify($params->{'logger'}, $BAD_CACHE_MSG);
	}

	# Normalise supported / supported_languages alias
	$params->{'supported'} ||= $params->{'supported_languages'};
	unless(defined($params->{supported})) {
		if(my $logger = $params->{'logger'}) {
			$logger->error('You must give a list of supported languages');
		}
		Carp::croak('You must give a list of supported languages');
	}
	my $supported = _check_supported($params->{'supported'}, $params->{'logger'});

	my $cache = $params->{cache};
	my $info  = $params->{info};

	_check_info($info);

	my $geo_providers = _check_geo_providers($params->{'geo_providers'}, $params->{'logger'});
	my $tz_providers = _check_timezone_providers($params->{'timezone_providers'} // _keyed_tz_providers($params->{'ip_api_key'}), $params->{'logger'});
	_check_ip_api_key($params->{'ip_api_key'});
	# After Object::Configure, which may have set it from a file or the
	# environment (as a string)
	my $timeout = _check_timeout($params->{'timeout'}, $params->{'logger'});

	# Keys starting "_" are the object's state, which no argument, file or
	# environment variable may set: it would skip every check.  The ones
	# Object::Configure adds for reloading its files stay.
	delete @{$params}{grep { /\A_/ && !/\A_config_(?:file|files|sections)\z/ } keys %{$params}};

	my $self = bless {
		%{$params},
		_supported       => $supported,
		_cache           => $cache,
		_info            => $info,
		_syslog          => $params->{syslog},
		_dont_use_ip     => $params->{dont_use_ip} || 0,
		_geo_providers   => $geo_providers,
		_timezone_providers => $tz_providers,
		timeout          => $timeout,
		($env ? (_env => $env) : ()),
		_have_mmdb       => $GEO_UNKNOWN,
		_have_ipcountry  => $GEO_UNKNOWN,
		_have_geoip      => $GEO_UNKNOWN,
		_have_geoipfree  => $GEO_UNKNOWN,
		_debug           => $params->{debug} || 0,
	}, $class;

	# Try to restore the answers saved by DESTROY for this visitor.  Only the
	# fields in %RESTORABLE are taken from the cache, each checked against
	# its pattern: the cache can be written by others (world-writable /tmp,
	# unauthenticated Redis), so a hostile entry must not set the logger,
	# the supported list, dont_use_ip, or an HTML/path payload as a language.
	my $request = $self->_env();
	if($cache && $request->{'REMOTE_ADDR'}) {
		# Premise: DESTROY builds its key from the checked list.
		# Conclusion: so must this look-up, or "en-uk" reads one key and
		# writes another and the cache never hits.
		my $key = _build_cache_key($request->{'REMOTE_ADDR'}, { supported => $supported }, $class, $info, $request);
		# No key means REMOTE_ADDR is not a valid address: do not cache
		if(defined($key) && (my $frozen = _cache_call($params, $cache, 'get', $key))) {
			# JSON rather than Storable::thaw: Storable can run code via
			# STORABLE_thaw hooks in a crafted blob; JSON cannot.  A blob that
			# is not JSON (e.g. a legacy Storable entry) is quietly rebuilt.
			if(my $rc = _thaw_state($frozen)) {
				if(_malformed_fields($rc)) {
					my $msg = "Discarding malformed cache entry for $key";
					_notify($params->{'logger'}, $msg);
					_cache_call($params, $cache, 'remove', $key);
				} else {
					$self->{$_} = $rc->{$_} for grep { defined $rc->{$_} } keys %RESTORABLE;
					# DESTROY need not decode these bytes a second time
					$self->{_read} = [ $frozen, $rc ];

					# A lang= CGI parameter overrides the browser, so the
					# cached language choice may be stale: work it out again
					if(_info_lang($info)) {
						delete @{$self}{@LANGUAGE_FIELDS};
					}
				}
			}
		}
	}

	return $self;
}

=head2 from_env($env)

A constructor for L<PSGI> and L<Plack> applications, where the request is in
a hash (C<$env>) passed to your program instead of in C<%ENV>. The other arguments are
those of L</new>.

    sub app {
        my $env = shift;
        my $l = CGI::Lingua->from_env($env, supported => ['en', 'fr']);
        return [ 200,
            [ 'Content-Type' => 'text/plain', @{$l->language_headers()} ],
            [ $l->language() ] ];
    }

The object takes its own copy of these values, and never reads them from
C<%ENV>: C<REMOTE_ADDR>, C<HTTP_ACCEPT_LANGUAGE>, C<HTTP_USER_AGENT>,
C<HTTP_CF_IPCOUNTRY>, C<GEOIP_COUNTRY_CODE>, C<LC_ALL>, C<LC_MESSAGES> and
C<LANG>. So objects for different requests can be used side by side, and
changing C<%env> afterwards makes no difference to them. Create one object
for each request.

Settings of the whole program, such as C<CGI__Lingua__timeout> or
C<http_proxy>, still come from C<%ENV>.

A L<CGI::Info> object given as C<info> reads C<%ENV> itself. Under PSGI, pass
instead any object whose C<lang()> method returns the C<lang> parameter.

If there is no C<REMOTE_ADDR> in C<%env>, L</time_zone> gives the time zone of
the server, as on the command line.

=head3 API SPECIFICATION

=head4 Input

    {
        env       => { type => 'hashref', position => 0 },
        supported => { type => 'string|arrayref', optional => 0 },
    }

The other arguments of L</new> may be given too.

=head4 Output

    {
        type => 'object',
        isa  => 'CGI::Lingua',
    }

=head4 Domains

    Input          Valid                         Invalid and the result
    -------------  ----------------------------  ---------------------------------
    env            a hash reference, even empty  anything else: croak
    values in env  plain strings                 references and undef are left out

=head3 EXAMPLE

    my $l = CGI::Lingua->from_env(
        { HTTP_ACCEPT_LANGUAGE => 'fr', REMOTE_ADDR => '8.8.8.8' },
        supported => ['en', 'fr'],
    );
    print $l->language(), "\n";	# French

=head3 MESSAGES

C<from_env()> dies with the messages of L</new>, and:

    "from_env: env must be a hash reference"
        - the first argument is not a hash reference

=cut

# Major premise: Only @REQUEST_KEYS describe a request.
# Minor premise: Any hash, which may hold references or other keys.
# Impossible: A reference as a request value; an answer carried over from
#	another object.
sub from_env
{
	my ($class, $env, @args) = @_;

	Carp::croak('from_env: env must be a hash reference') unless(ref($env) eq 'HASH');

	# A new object even when called on one: a copy would keep the answers
	# worked out for another request
	$class = ref($class) if(ref($class));

	my $params = Params::Get::get_params('supported', @args);
	my %request = map { $_ => $env->{$_} } grep { defined($env->{$_}) && !ref($env->{$_}) } @REQUEST_KEYS;

	return $class->new({ %{$params || {}}, _env => \%request });
}

# -- _env ------------------------------------------------------------------
# Purpose:      The request this object is about: from_env()'s copy, else %ENV
#               as it is now.  Never read a request variable from %ENV directly.
# Major premise: A request has one source of variables.
# Minor premise: from_env() stored a copy, or it did not.
# Impossible: A mixture of the copy and %ENV.
sub _env
{
	my $self = shift;

	return $self->{'_env'} || \%ENV;
}

# -- _notify ---------------------------------------------------------------
# Purpose:      Warn where there may be no object yet to warn through.
# Entry:        $logger -- anything; used only if it is an object with warn()
#               $msg -- the message
# Major premise: A warning is never lost.
# Minor premise: The logger may be missing or not yet an object.
# Impossible: Neither the logger nor carp being told.
sub _notify
{
	my ($logger, $msg) = @_;

	if(Scalar::Util::blessed($logger) && $logger->can('warn')) {
		$logger->warn($msg);
	} else {
		Carp::carp($msg);
	}
	return;
}

# -- _check_logger ---------------------------------------------------------
# Purpose:      Refuse an object that cannot be used as a logger.
# Entry:        $logger -- the logger argument, in any form, or undef.
# Exit:         Returns nothing; croaks on an object without warn/info/error.
# Major premise: A logger object is told things with warn, info and error.
# Minor premise: Anything that is not an object is a form that
#	Object::Configure turns into a Log::Abstraction.
# Impossible: a blessed logger that lacks one of the three.
sub _check_logger
{
	my $logger = $_[0];

	return unless(Scalar::Util::blessed($logger));
	unless($logger->can('warn') && $logger->can('info') && $logger->can('error')) {
		Carp::croak('Logger must be a blessed object with warn/info/error methods');
	}
	return;
}

# -- _check_supported -------------------------------------------------------
# Major premise: everything that reads _supported treats it as an array
#                reference of language tags, with no "en-uk".
# Minor premise: a caller may give new(), or a copy, a string, a list with
#                junk in it, or some other reference.
# Conclusion:    every list passes through here before it is stored, so no
#                reader needs to check it again.
# Impossible afterwards: a string or hash in _supported; an entry that is
#                undef, a reference, or not a tag.
# Entry:         $given -- defined; $logger -- if any
# Exit:          A new arrayref; the caller's array is not changed.
# Side Effects:  Croaks for the wrong type; warns about each entry dropped
#                or rewritten.
sub _check_supported
{
	my ($given, $logger) = @_;

	if(ref($given)) {
		Carp::croak('List of supported languages must be an array ref') if(ref($given) ne 'ARRAY');
	} elsif((length($given) < 2) || (length($given) > 5)) {
		Carp::croak('Supported languages must be the short code');
	}

	# Keep only entries that are language tags ("en", "en-gb", "es-419").
	# undef, references (including a list that contains itself), '' and words
	# such as "english" could never match and would make I18N::AcceptLanguage
	# warn; say so rather than drop them silently.
	my @supported;
	for my $item (ref($given) ? @{$given} : ($given)) {
		my $entry = $item;	# a copy: the loop variable aliases the caller's array
		unless(defined($entry) && !ref($entry) && ($entry =~ $SUPPORTED_RE)) {
			_notify($logger, q{Ignoring '} . _printable($entry) . q{' in the supported list: not a language code});
			next;
		}
		if(lc($entry) eq $DEPRECATED_EN_UK) {
			# Same rule as the header: en-uk is en-gb
			_notify($logger, "Resetting country code to GB for $entry");
			$entry = $CANONICAL_EN_GB;
		}
		push @supported, $entry;
	}
	return \@supported;
}

# -- _check_providers ------------------------------------------------------
# Purpose:      Turn a geo_providers or timezone_providers argument into the
#               list that is walked.
# Entry:        $arg -- the argument's name, for messages
#               $wanted -- undef (use the default), a name, or an arrayref of
#                          names and { url => ..., field => ... } hashes
#               $builtins -- hashref of the known names
#               $default -- arrayref of names
#               $logger -- new()'s logger, if any
# Exit:         Arrayref of { name, url, field, throttle }, possibly empty.
# Side Effects: Croaks for another kind of value; warns about and drops an
#               entry it cannot use, so a mistake never adds a look-up.
# Major premise: Only known or well formed providers are ever asked.
# Minor premise: undef, a name, or an array of names and hashes.
# Impossible: A URL that is not http(s) with {ip} after the host; a key
#	printed in a warning.
sub _check_providers
{
	my ($arg, $wanted, $builtins, $default, $logger) = @_;

	$wanted //= [ @{$default} ];
	$wanted = [ $wanted ] unless ref($wanted);
	Carp::croak("$arg must be an array ref or a provider name") unless(ref($wanted) eq 'ARRAY');

	my @providers;
	for my $entry (@{$wanted}) {
		if(defined($entry) && !ref($entry) && exists($builtins->{$entry})) {
			push @providers, { name => $entry, %{$builtins->{$entry}} };
			next;
		}
		if(ref($entry) eq 'HASH') {
			my ($url, $field) = @{$entry}{qw(url field)};
			if(defined($url) && !ref($url) && ($url =~ $PROVIDER_URL_RE)) {
				my $host = $1;
				if(defined($field) && !ref($field) && ($field =~ $PROVIDER_FIELD_RE)) {
					push @providers, { name => $host, url => $url, field => $field };
					next;
				}
			}
		}
		# A hash is not printed: its URL may hold an API key
		my $what = ref($entry) ? 'a ' . ref($entry) . ' reference' : q{'} . _printable($entry) . q{'};
		my $msg = "Ignoring $what in $arg: not a known provider or a { url, field } hash";
		_notify($logger, $msg);
	}
	return \@providers;
}

# Major premise: The two provider lists obey the same rules.
# Minor premise: They differ only in the known names and the default.
# Impossible: One list accepting what the other rejects for its form.
sub _check_geo_providers
{
	my ($wanted, $logger) = @_;

	return _check_providers('geo_providers', $wanted, \%GEO_PROVIDERS, \@DEFAULT_GEO_PROVIDERS, $logger);
}

# Major premise: The two provider lists obey the same rules.
# Minor premise: They differ only in the known names and the default.
# Impossible: One list accepting what the other rejects for its form.
sub _check_timezone_providers
{
	my ($wanted, $logger) = @_;

	return _check_providers('timezone_providers', $wanted, \%TZ_PROVIDERS, \@DEFAULT_TZ_PROVIDERS, $logger);
}

# Major premise: A caller who has a key for a service means to use it.
# Minor premise: A key, or none, and no timezone_providers.
# Impossible: A key that is never sent anywhere.
sub _keyed_tz_providers
{
	my $key = shift;

	return $key ? [ @KEYED_TZ_PROVIDERS ] : undef;
}

# Croak rather than ignore a bad key: ignoring it would send the visitor's
# address over plain HTTP when the caller asked for HTTPS
# Major premise: A caller who gives a key has asked for HTTPS.
# Minor premise: No key, "", a good key or a bad one.
# Impossible: Silently falling back to plain HTTP because the key is bad.
sub _check_ip_api_key
{
	my $key = shift;

	return if(!defined($key) || (!ref($key) && ($key eq '')));
	Carp::croak('ip_api_key contains invalid characters') if(ref($key) || ($key !~ $PRO_KEY_RE));
	return;
}

# -- _check_timeout --------------------------------------------------------
# Purpose:      The number of seconds to wait for a web service.
# Entry:        $value -- the timeout argument, which may come from a config
#                         file or the environment; undef for the default
#               $logger -- if any
# Exit:         A positive number.
# Side Effects: Warns about any other value and gives the default: a typo in a
#               config file must not take down the request.
# Major premise: Every web request has a positive time limit.
# Minor premise: undef, a number, or a typo from a config file.
# Impossible: A zero, negative or missing timeout; a die.
sub _check_timeout
{
	my ($value, $logger) = @_;

	return $DEFAULT_TIMEOUT unless(defined($value));
	return $1 + 0 if(!ref($value) && ($value =~ $TIMEOUT_RE) && ($1 > 0));

	my $msg = q{Ignoring timeout '} . _printable($value) . "': not a positive number of seconds; using $DEFAULT_TIMEOUT";
	_notify($logger, $msg);
	return $DEFAULT_TIMEOUT;
}

# -- _build_cache_key ----------------------------------------------------------
# Purpose:      Produce a deterministic string key for the per-request cache
#               entry stored in new() and DESTROY().
# Entry:        $addr  -- IP string (not yet taint-checked; used read-only here)
#               $params -- constructor params hashref
#               $class  -- package name
#               $info   -- optional CGI::Info object
#               $env    -- the request's variables, default %ENV
# Exit:         A plain string key of the form "ip/lang/lang1/lang2/..."
# Major premise: A key holds only checked values.
# Minor premise: The address, language and list all come from outside.
# Impossible: A key without a valid address; CR or LF in a key.
sub _build_cache_key
{
	my ($addr, $params, $class, $info, $env) = @_;

	# Every part of the key comes from the visitor or the caller, and cache
	# backends such as Memcached treat CR, LF and spaces in a key as protocol.
	# So the key is built only from checked values, and there is no key (and
	# so no caching) when the address is not a valid one.
	my $ip = _untaint_ip($addr);
	return undef unless(defined($ip) && _is_address($ip));
	my $key = "$ip/";

	# Include the requested language (if determinable) so different
	# Accept-Language values get distinct cache slots for the same IP.
	# Both sources are validated; spaces are not significant in the header.
	my $l;
	if(defined($l = _info_lang($info)) || defined($l = $class->_what_language($env))) {
		$l =~ s/[ \t]+//g;
		$key .= "$l/" if length($l);
	}

	# Fix: was ref($params->{'supported'} eq 'ARRAY') -- eq was inside ref(),
	# so ref() always received a boolean (1 or ''), never the arrayref itself.
	# Only entries that new() would keep are used.
	my @supported = ref($params->{'supported'}) eq 'ARRAY' ? @{$params->{supported}} : ($params->{'supported'});
	$key .= join('/', grep { defined($_) && !ref($_) && ($_ =~ $SUPPORTED_RE) } @supported);

	return $key;
}

# -- _untaint_ip ----------------------------------------------------------
# Purpose:      Check that a value has the shape of an IP address and return
#               an untainted copy.  The single place REMOTE_ADDR is checked,
#               so country(), time_zone() and the cache key always agree.
# Entry:        $raw -- any scalar.
# Exit:         The address, or undef.  \z, not $, so "1.2.3.4\n" is refused.
# Notes:        Shape only: country() then range-checks with is_ipv4/is_ipv6.
# Major premise: REMOTE_ADDR is checked in this one place.
# Minor premise: Any scalar.
# Impossible: An answer holding anything but the shape of an address,
#	including a trailing newline.
sub _untaint_ip
{
	my $raw = shift;
	return undef unless defined($raw) && !ref($raw);
	return $raw =~ $IP_SHAPE_RE ? $1 : undef;
}

# -- _is_address ------------------------------------------------------------
# Purpose:      Is this an address, not just something shaped like one?
# Entry:        $ip -- from _untaint_ip().
# Exit:         True for an IPv4 or IPv6 address.
# Notes:        The pure-Perl checks, so that no optional module is needed.
# Major premise: _untaint_ip() passes "bad" and "999.999.999.999".
# Minor premise: _is_ipv4() and _is_ipv6() check ranges and groups.
# Impossible: True for either of those.
sub _is_address
{
	my $ip = shift;
	return _is_ipv4($ip) || _is_ipv6($ip);
}

# -- _cache_call ----------------------------------------------------------
# Purpose:      Call get/set/remove on the caller-supplied cache without
#               letting a cache failure take down the request.  The cache only
#               saves time, so a broken backend (full disc, unreachable Redis,
#               CHI with on_get_error => 'die') must degrade to "not cached".
# Entry:        $self   -- a CGI::Lingua object, or new()'s params hashref
#                         (used only to find a logger);
#               $cache  -- the cache object; $method -- 'get', 'set' or 'remove';
#               @args   -- passed to the method unchanged.
# Exit:         The method's scalar result, or undef if it died.
# Side Effects: Warns "Cache <method> failed: <error>" on failure.
# Major premise: The cache only saves time.
# Minor premise: A backend may die.
# Impossible: A cache failure reaching the caller, or changing its $@.
sub _cache_call
{
	my ($self, $cache, $method, @args) = @_;

	local $@;
	my $rc;
	return $rc if eval { local $SIG{__DIE__}; $rc = $cache->$method(@args); 1 };

	my $err = $@ || 'unknown error';
	$err =~ s/\s+\z//;
	my $msg = "Cache $method failed: $err";
	if(Scalar::Util::blessed($self)) {
		$self->_warn({ warning => $msg });
	} else {
		_notify((ref($self) eq 'HASH') ? $self->{'logger'} : undef, $msg);
	}
	return;
}

# -- _info_lang -----------------------------------------------------------
# Purpose:      Ask the CGI::Info-style object for the lang= parameter without
#               letting a broken object (an AUTOLOAD that dies) end the request.
# Entry:        $info -- the info object, or undef;
#               $self -- optional object to warn through when the value is bad.
# Exit:         The validated, untainted lang value, or undef if there is none,
#               the call died, or the value is not a plausible language list.
# Major premise: lang= is as hostile as any header.
# Minor premise: No object, a dying one, or any value.
# Impossible: An answer that does not match $ACCEPT_LANG_RE.
sub _info_lang
{
	my ($info, $self) = @_;

	return undef unless $info;
	local $@;
	my $lang;
	return undef unless eval { local $SIG{__DIE__}; $lang = $info->lang(); 1 };
	return undef unless defined($lang) && length($lang);

	# lang= comes from the query string, so it is as hostile as any header:
	# same character set and length cap as HTTP_ACCEPT_LANGUAGE
	return $1 if !ref($lang) && ($lang =~ $ACCEPT_LANG_RE);
	$self->_warn({ warning => 'lang parameter contains invalid characters; ignoring' }) if ref($self);
	return undef;
}

# -- _cache_get_valid -----------------------------------------------------
# Purpose:      Read a value from the cache and use it only if it has the
#               shape CGI::Lingua itself stores.  The cache may be shared or
#               writable by others; a poisoned entry ("<script>", a hashref,
#               "../../etc") must never become a language or country.
# Entry:        $key -- full cache key; $re -- the pattern the value must match.
# Exit:         The value, or undef on a miss or a malformed value.
# Side Effects: A malformed value is removed and "Discarding malformed cache
#               entry for <key>" is warned (the value itself is not logged:
#               it is attacker-controlled).
# Major premise: The cache is writable by others.
# Minor premise: A miss, a good value or a poisoned one.
# Impossible: A value that does not match $re being returned or kept.
sub _cache_get_valid
{
	my ($self, $key, $re) = @_;

	my $value = $self->_cache_call($self->{_cache}, 'get', $key);
	return $value if !defined($value) || (!ref($value) && ($value =~ $re));

	$self->_warn({ warning => "Discarding malformed cache entry for $key" });
	$self->_cache_call($self->{_cache}, 'remove', $key);
	return;
}

# -- _thaw_state -----------------------------------------------------------
# Purpose:      Decode an object's cache entry, as saved by DESTROY.
# Entry:        $frozen -- whatever the cache returned.
# Exit:         A hashref, or undef if it is not a JSON object.
# Major premise: Reading a cache entry never runs code.
# Minor premise: Any scalar.
# Impossible: Anything but a hash reference or undef.
sub _thaw_state
{
	my $frozen = shift;

	return undef unless defined($frozen);
	local $@;
	my $rc = eval { local $SIG{__DIE__}; JSON::MaybeXS::decode_json($frozen) };
	return (ref($rc) eq 'HASH') ? $rc : undef;
}

# -- _malformed_fields -----------------------------------------------------
# Purpose:      Name the fields of a decoded cache entry that do not have the
#               shape CGI::Lingua stores.
# Entry:        $state -- hashref from _thaw_state().
# Exit:         The names, or the empty list if the entry may be used.
# Major premise: Each restorable field has one shape.
# Minor premise: A decoded entry from outside.
# Impossible: A field outside %RESTORABLE being judged, or restored.
sub _malformed_fields
{
	my $state = shift;

	my @bad = grep {
		defined($state->{$_}) && (ref($state->{$_}) || ($state->{$_} !~ $RESTORABLE{$_}))
	} sort keys %RESTORABLE;
	return @bad if(@bad);

	# The language fields are worked out together, so they must agree: no
	# code without a language that matched, and no region or match without
	# a code
	my @codes = grep { defined($state->{$_}) } qw(_slanguage_code_alpha2 _sublanguage_code_alpha2 _sublanguage_code);
	my $language = $state->{_slanguage} // '';
	return @codes if($language eq $UNKNOWN);
	return if(defined($state->{_slanguage_code_alpha2}));
	return (($language ne '') ? '_slanguage' : (), grep { $_ eq '_sublanguage_code_alpha2' } @codes);
}

# Some of the information takes a long time to work out, so cache what we can
# Major premise: A cache entry only ever gains answers.
# Minor premise: The object knows some, all or none of them.
# Impossible: A write with nothing new; a mixture of two negotiations; a
#	change to the caller's $@.
sub DESTROY {
	# Destructors run at arbitrary points, e.g. while the caller is examining $@
	local ($@, $!);
	if(defined($^V) && ($^V ge 'v5.14.0')) {
		return if ${^GLOBAL_PHASE} eq 'DESTRUCT';
	}
	my $self = shift;
	return unless ref($self);

	my $request = $self->_env();
	return unless $request->{'REMOTE_ADDR'};

	my $cache = $self->{_cache};
	return unless $cache;

	my $key = _build_cache_key(
		$request->{'REMOTE_ADDR'},
		{ supported => $self->{_supported} },
		ref($self),
		$self->{_info},
		$request,
	);
	return unless defined($key);	# REMOTE_ADDR is not a valid address

	# Add what this object worked out to what the entry already holds.  An
	# earlier object may have saved only the country, say, or nothing at all,
	# and that must not stop the rest from being saved.  What is there wins;
	# an entry new() would not accept is replaced.
	#
	# Premise 1: the entry is still read, as it may have changed or gone.
	# Premise 2: the same bytes decode to the same fields.
	# Conclusion: what new() decoded and checked can stand for them.
	my $frozen = $self->_cache_call($cache, 'get', $key);
	my $old;
	if($self->{_read} && defined($frozen) && ($frozen eq $self->{_read}[0])) {
		$old = $self->{_read}[1];
	} else {
		$old = _thaw_state($frozen);
		$old = {} if(!$old || _malformed_fields($old));
	}

	# Only the fields new() will accept back (see %RESTORABLE): not loggers,
	# file handles or geo-module objects
	my %state = map { $_ => $old->{$_} } keys %RESTORABLE;
	my $added;
	for my $group (\@LANGUAGE_FIELDS, \@COUNTRY_FIELDS) {
		my $marker = $group->[0];
		next if(defined($state{$marker}) || !defined($self->{$marker}));
		$state{$_} = $self->{$_} for @{$group};
		$added = 1;
	}
	return unless($added);

	$self->_debug("Storing self in cache as $key");

	# JSON is used instead of Storable so that a compromised cache backend
	# cannot deliver a blob that executes code via STORABLE_thaw hooks.
	$self->_cache_call($cache, 'set', $key, JSON::MaybeXS::encode_json(\%state), $CACHE_TTL_LONG);
}

=head2 language

Returns the name of the language to show to the visitor, in English,
for example C<'English'>, C<'French'> or C<'Japanese'>.
The language is always one of the languages in your C<supported> list.

Variants are handled sensibly.
If a visitor asks for American English (C<en-us>)
and your site only has British English (C<en-gb>),
C<language()> returns C<'English'>.

If none of the languages that the visitor wants is in your C<supported> list,
C<language()> returns the string C<'Unknown'>.
It never returns C<undef>.

=head3 API SPECIFICATION

=head4 Input

    {}

=head4 Output

    {
        type => 'string',
        min  => 1,
    }

=head4 Domains

No arguments. The request is the input:

    Input                 Valid                      Invalid and the result
    --------------------  -------------------------  ------------------------------
    HTTP_ACCEPT_LANGUAGE  1 to 256 of A-Z a-z 0-9    257 or more, other characters:
                          - , ; = . * space tab      ignored with a warning
    q value               0 (refused), or up to 1    above 1, negative, 4 decimals:
                          with at most 3 decimals    the tag is dropped
    lang parameter        as HTTP_ACCEPT_LANGUAGE;   ignored with a warning
                          it is used first
    LC_ALL, LC_MESSAGES,  1 to 256 of A-Z a-z 0-9    ignored with a warning, and no
    LANG                  _ . - @; C and POSIX name  later variable is read
                          no language

=head3 EXAMPLE

    local $ENV{HTTP_ACCEPT_LANGUAGE} = 'fr,en;q=0.9';
    my $l = CGI::Lingua->new(supported => ['en', 'fr']);
    print $l->language();   # "French"

    local $ENV{HTTP_ACCEPT_LANGUAGE} = 'de';
    my $l = CGI::Lingua->new(supported => ['en', 'fr']);
    print $l->language();   # "Unknown"

=head3 MESSAGES

The first call to L</language> (or any other language method) warns, and
ignores the value, when one of its inputs is not acceptable:

    "lang parameter contains invalid characters; ignoring"
    "HTTP_ACCEPT_LANGUAGE contains invalid characters; ignoring"
    "LC_ALL contains invalid characters; ignoring"
    "LC_MESSAGES contains invalid characters; ignoring"
    "LANG contains invalid characters; ignoring"

It also warns when it changes the deprecated tag C<en-uk> into C<en-gb>:

    "Resetting country code to GB for ..."

and when it cannot name the region of the tag that it matched, in which case
L</sublanguage> is C<'Unknown'>:

    "Can't determine values for ..."

=cut

# Major premise: The language is negotiated at most once, on first use.
# Minor premise: _find_language() always leaves _slanguage true.
# Impossible: A second negotiation on the same object.
sub language {
	my $self = $_[0];

	$self->_find_language() unless $self->{_slanguage};
	return $self->{_slanguage};
}

=head2 preferred_language

Another name for L</language>. It takes no arguments and returns the same value.

=head3 API SPECIFICATION

=head4 Input

    {}

=head4 Output

    {
        type => 'string',
        min  => 1,
    }

=head4 Domains

No arguments. The domain is that of the request: see L</language>.

=cut

# Major premise: An alias gives its method's answer.
# Minor premise: It is called with the same object.
# Impossible: An answer that differs from that method's.
sub preferred_language
{
	my $self = shift;
	return $self->language(@_);
}

=head2 name

Another name for L</language>, so that a CGI::Lingua object can be used where a
L<Locale::Object::Language> object is expected.

=head3 API SPECIFICATION

=head4 Input

    {}

=head4 Output

    {
        type => 'string',
        min  => 1,
    }

=head4 Domains

No arguments. The domain is that of the request: see L</language>.

=cut

# Major premise: An alias gives its method's answer.
# Minor premise: It is called with the same object.
# Impossible: An answer that differs from that method's.
sub name {
	my $self = $_[0];
	return $self->language();
}

=head2 sublanguage

Returns the name of the variant (usually a country) of the chosen language,
for example C<'United Kingdom'> when the chosen language is C<en-gb>.

Returns C<undef> when there is no variant, for example when the chosen
language is just C<en>, or when no language was found.

=head3 API SPECIFICATION

=head4 Input

    {}

=head4 Output

    {
        type     => 'string',
        min      => 1,
        optional => 1,
    }

=head4 Domains

No arguments. The domain is that of the request: see L</language>.

=head3 EXAMPLE

    local $ENV{HTTP_ACCEPT_LANGUAGE} = 'en-gb';
    my $l = CGI::Lingua->new(supported => ['en-gb']);
    print $l->sublanguage();   # "United Kingdom"

=cut

# Major premise: The language is negotiated at most once, on first use.
# Minor premise: _find_language() always leaves _slanguage true.
# Impossible: A second negotiation on the same object.
sub sublanguage {
	my $self = $_[0];

	$self->_trace('Entered sublanguage');
	$self->_find_language() unless $self->{_slanguage};
	$self->_trace('Leaving sublanguage ', ($self->{_sublanguage} || 'undef'));
	return $self->{_sublanguage};
}

=head2 language_code_alpha2

Returns the two-letter code (ISO 639-1) of the chosen language,
for example C<'en'> when the chosen language is C<en-gb>.

Returns C<undef> when none of the languages that the visitor wants is in your
C<supported> list (that is, when L</language> returns C<'Unknown'>).

=head3 API SPECIFICATION

=head4 Input

    {}

=head4 Output

    {
        type     => 'string',
        min      => 2,
        max      => 2,
        optional => 1,
    }

=head4 Domains

No arguments. The domain is that of the request: see L</language>.

=head3 EXAMPLE

    local $ENV{HTTP_ACCEPT_LANGUAGE} = 'en-gb';
    my $l = CGI::Lingua->new(supported => ['en-gb']);
    print $l->language_code_alpha2();   # "en"

=cut

# Major premise: The language is negotiated at most once, on first use.
# Minor premise: _find_language() always leaves _slanguage true.
# Impossible: A second negotiation on the same object.
sub language_code_alpha2 {
	my $self = $_[0];

	$self->_trace('Entered language_code_alpha2');
	$self->_find_language() unless $self->{_slanguage};
	$self->_trace('language_code_alpha2 returns ', $self->{_slanguage_code_alpha2});
	return $self->{_slanguage_code_alpha2};
}

=head2 code_alpha2

Another name for L</language_code_alpha2>, kept so that old programs still work.

=head3 API SPECIFICATION

=head4 Input

    {}

=head4 Output

    {
        type     => 'string',
        min      => 2,
        max      => 2,
        optional => 1,
    }

=head4 Domains

No arguments. The domain is that of the request: see L</language>.

=cut

# Major premise: An alias gives its method's answer.
# Minor premise: It is called with the same object.
# Impossible: An answer that differs from that method's.
sub code_alpha2 {
	my $self = $_[0];
	return $self->language_code_alpha2();
}

=head2 sublanguage_code_alpha2

Returns the two-letter code of the variant of the chosen language,
in lower case, for example C<'gb'> when the chosen language is C<en-gb>.

Returns C<undef> when there is no variant.

=head3 API SPECIFICATION

=head4 Input

    {}

=head4 Output

    {
        type     => 'string',
        min      => 2,
        max      => 2,
        optional => 1,
    }

=head4 Domains

No arguments. The domain is that of the request: see L</language>.

=head3 EXAMPLE

    local $ENV{HTTP_ACCEPT_LANGUAGE} = 'en-gb';
    my $l = CGI::Lingua->new(supported => ['en-gb']);
    print $l->sublanguage_code_alpha2();   # "gb"

=cut

# Major premise: The language is negotiated at most once, on first use.
# Minor premise: _find_language() always leaves _slanguage true.
# Impossible: A second negotiation on the same object.
sub sublanguage_code_alpha2 {
	my $self = $_[0];

	$self->_find_language() unless $self->{_slanguage};
	return $self->{_sublanguage_code_alpha2};
}

=head2 sublanguage_code

Returns the region code of the variant of the chosen language, in lower case:
a two-letter country code (C<'gb'>), a three-digit UN M.49 area (C<'419'>,
Latin America and the Caribbean, as in C<es-419>), or a three-letter country
code (C<'arg'>) if that is how your C<supported> list spells it.

It differs from L</sublanguage_code_alpha2> only for the three-character
codes, for which that method returns C<undef>.

Returns C<undef> when there is no variant.

=head3 API SPECIFICATION

=head4 Input

    {}

=head4 Output

    {
        type     => 'string',
        min      => 2,
        max      => 3,
        optional => 1,
    }

=head4 Domains

No arguments. The domain is that of the request: see L</language>.

=head3 EXAMPLE

    local $ENV{HTTP_ACCEPT_LANGUAGE} = 'es-419';
    my $l = CGI::Lingua->new(supported => ['es-419']);
    print $l->sublanguage_code(), "\n";	# 419
    print $l->sublanguage(), "\n";	# Latin America and the Caribbean

=cut

# Major premise: Any kind of region has one accessor.
# Minor premise: _sublanguage_code is set, or only the two letter field (an
#	old cache entry).
# Impossible: Two different regions from one negotiation.
sub sublanguage_code {
	my $self = $_[0];

	$self->_find_language() unless $self->{_slanguage};
	return $self->{_sublanguage_code} // $self->{_sublanguage_code_alpha2};
}

=head2 requested_language

Returns, in English, the language that the visitor asked for,
B<whether or not your site supports it>.
Use it to tell the visitor that their language is not available.

If the visitor asked for a variant, it is shown in brackets,
for example C<'English (United Kingdom)'>. A variant that is not a known
country code is shown as it was sent, for example C<'English (Unknown: zz)'>.

Returns C<'Unknown'> when the visitor's language cannot be found at all.
It never returns C<undef>.

=head3 API SPECIFICATION

=head4 Input

    {}

=head4 Output

    {
        type => 'string',
        min  => 1,
    }

=head4 Domains

No arguments. The domain is that of the request: see L</language>.

=head3 EXAMPLE

    local $ENV{HTTP_ACCEPT_LANGUAGE} = 'en-gb';
    my $l = CGI::Lingua->new(supported => ['en']);
    print $l->language();             # "English"
    print $l->requested_language();   # "English (United Kingdom)"

    local $ENV{HTTP_ACCEPT_LANGUAGE} = 'de';
    my $l = CGI::Lingua->new(supported => ['en']);
    print $l->language();             # "Unknown"
    print $l->requested_language();   # "German"

=cut

# Major premise: The answer is always a string.
# Minor premise: _find_language() sets 'Unknown' before anything else.
# Impossible: undef.
sub requested_language {
	my $self = $_[0];

	$self->_find_language() unless $self->{_rlanguage};
	return $self->{_rlanguage};
}

=head2 lookup_chain

Returns a reference to an array of the language tags to try for this visitor,
best first, following the "lookup" scheme of RFC 4647 (section 3.4).

The visitor's choices are taken from the same place as for L</language>:
the C<lang> parameter, then C<Accept-Language>, then the locale when run on
the command line. Each choice, in the order of its C<q> value, is followed by
ever shorter forms of itself. For
C<Accept-Language: zh-Hant-TW, fr-CA;q=0.8> the answer is

    ['zh-Hant-TW', 'zh-Hant', 'zh', 'fr-CA', 'fr']

Tags are given their usual spelling (C<zh-Hant-TW>), C<_> becomes C<->, and
C<en-uk> becomes C<en-GB>. A tag given C<q=0>, or a C<q> that is not valid
(see L</language>), is left out, as are C<*> and
anything that is not a language tag. Each tag holds only letters, digits and
C<->, so it is safe to use in a file name.

The array is empty when the visitor expresses no preference. The visitor's IP
address is not used.

=head3 API SPECIFICATION

=head4 Input

    {}

=head4 Output

    {
        type => 'arrayref',
    }

=head4 Domains

No arguments. The domain is that of the request: see L</language>.

=head3 EXAMPLE

    for my $tag (@{$l->lookup_chain()}) {
        if(-r "messages/$tag.json") {
            load("messages/$tag.json");
            last;
        }
    }

=cut

# Major premise: A tag refused with q=0 is never offered.
# Minor premise: Truncating another tag could produce it again.
# Impossible: A repeated, refused or unsafe tag; the IP address having a
#	say.
sub lookup_chain
{
	my $self = shift;
	local ($@, $!);

	my $wanted = $self->_what_language();
	return [] unless(defined($wanted));

	# Tags refused with q=0 must not come back as the short form of another
	my %refused;
	for my $item (split(/,/, $wanted)) {
		my ($tag, $q) = _parse_weight($item);
		$refused{lc(_canonical_tag($tag))} = 1 if(defined($q) && ($q == 0) && ($tag =~ $RANGE_RE));
	}

	my (@chain, %seen);
	for my $token (@{$self->_sorted_tokens($wanted)}) {
		my $range = $token->[0];
		next unless($range =~ $RANGE_RE);
		my @subtags = split(/-/, _canonical_tag($range));
		while(@subtags) {
			my $tag = join('-', @subtags);
			push @chain, $tag unless($refused{lc($tag)} || $seen{lc($tag)}++);
			pop @subtags;
			# A lone letter or digit only introduces what followed it
			pop @subtags while(@subtags && (length($subtags[-1]) == 1));
		}
	}
	return \@chain;
}

=head2 lookup($default)

Returns the entry of your C<supported> list that best suits the visitor, by
RFC 4647 lookup: the first tag of L</lookup_chain> that is in the list. The
comparison ignores case and treats C<_> as C<->. The answer is spelt as in
your list.

When there is none, returns C<$default>, or C<undef> if you give none.

This is stricter and simpler than L</language>, and does not change what that
returns. A visitor asking for C<en-GB> gets your C<en>, but one asking for
C<en> does not get your C<en-GB>: list both if you want that. Unlike
L</language>, it works with tags such as C<zh-Hant> and C<es-419>.

=head3 API SPECIFICATION

=head4 Input

    {
        default => { type => 'string', optional => 1, position => 0 },
    }

=head4 Output

    {
        type     => 'string',
        optional => 1,
    }

=head4 Domains

    Input    Valid                        Invalid and the result
    -------  ---------------------------  ----------------------
    default  any value, including "" and  none
             text outside ASCII; it is
             returned unchanged

=head3 EXAMPLE

    my $l = CGI::Lingua->new(supported => ['en', 'zh-Hant']);
    # Accept-Language: zh-Hant-TW
    print $l->lookup('en'), "\n";	# zh-Hant

=cut

# Major premise: _supported is an array of tags (see _check_supported).
# Minor premise: The chain may be empty.
# Impossible: An answer that is neither in the list nor the default.
sub lookup
{
	my ($self, $default) = @_;

	my %supported;
	for my $entry (@{$self->{_supported}}) {
		(my $key = lc($entry)) =~ tr/_/-/;
		$supported{$key} //= $entry;
	}

	for my $tag (@{$self->lookup_chain()}) {
		return $supported{lc($tag)} if(exists($supported{lc($tag)}));
	}
	return $default;
}

=head2 content_language

Returns the tag of the language negotiated by L</language>, for the HTTP
C<Content-Language> header or the HTML C<lang> attribute: for example C<'en'>
or C<'en-GB'>.

Returns C<undef> when L</language> is C<'Unknown'>.

=head3 API SPECIFICATION

=head4 Input

    {}

=head4 Output

    {
        type     => 'string',
        optional => 1,
    }

=head4 Domains

No arguments. The domain is that of the request: see L</language>.

=head3 EXAMPLE

    my $tag = $l->content_language() // 'en';
    print qq{<html lang="$tag">\n};

=cut

# Major premise: A region means nothing without a language.
# Minor premise: The code and the region are each known or not.
# Impossible: A tag that starts with a hyphen or a region alone.
sub content_language
{
	my $self = shift;

	my $code = $self->language_code_alpha2();
	return undef unless($code);
	my $region = $self->sublanguage_code();
	return $region ? "$code-" . uc($region) : $code;
}

=head2 language_headers

Returns the HTTP headers that describe the choice of language, as a reference
to an array of names and values, the form PSGI uses:

    ['Content-Language' => 'en-GB', 'Vary' => 'Accept-Language']

C<Vary> tells caches that the page depends on the C<Accept-Language> header of
the request, so it is always returned. C<Content-Language> is left out when
there is no language to name.

Takes these optional arguments, as a list:

=over 4

=item * C<vary>

The C<Vary> value your program already has, for example C<'Cookie'>.
C<Accept-Language> is added to it unless it is there, or the value is C<*>.

=item * C<content_language>

The tag of the language you are really sending, if it is not
L</content_language>, for example the answer from L</lookup($default)>.

=back

B<Caching:> if the language can come from the visitor's IP address (no
C<dont_use_ip>), C<Vary> cannot express that, so do not let shared caches keep
the page (for example send C<Cache-Control: private>).

=head3 API SPECIFICATION

=head4 Input

    {
        vary             => { type => 'string', optional => 1 },
        content_language => { type => 'string', optional => 1 },
    }

=head4 Output

    {
        type => 'arrayref',
    }

=head4 Domains

    Input             Valid                         Invalid and the result
    ----------------  ----------------------------  ------------------------------
    vary              0 to 1024 of A-Z a-z 0-9      longer, CR, LF, others:
                      - _ * , space tab             warning; the value is dropped
    content_language  tags of 1 to 8 letters, then  "" and anything else: warning,
                      subtags of 1 to 8, separated  no Content-Language
                      by commas; undef for the
                      negotiated one

=head3 EXAMPLE

    my %headers = @{$l->language_headers(vary => 'Cookie')};
    print "$_: $headers{$_}\r\n" for sort keys %headers;

    # Name the language found by lookup()
    my $headers = $l->language_headers(content_language => $l->lookup('en'));

=head3 MESSAGES

These are warnings. C<language_headers()> does not die.

    "language_headers: ignoring an invalid vary value"
        - vary holds characters that do not belong in a list of header names
    "language_headers: ignoring an invalid content_language"
        - content_language is not a language tag, or a list of them; no
          Content-Language header is returned

=cut

# Major premise: No CR or LF goes into a header.
# Minor premise: Both arguments may come from the visitor.
# Impossible: A response without Vary: Accept-Language or "*"; an injected
#	header.
sub language_headers
{
	my ($self, %args) = @_;
	my @headers;

	my $language = $args{'content_language'};
	if(defined($language) && (ref($language) || ($language !~ $CONTENT_LANGUAGE_RE))) {
		$self->_warn({ warning => 'language_headers: ignoring an invalid content_language' });
		$language = undef;
	} elsif(!defined($language)) {
		$language = $self->content_language();
	}
	push @headers, 'Content-Language' => $language if(defined($language));

	# Both arguments go into a response header: no CR or LF
	my $vary = $args{'vary'} // '';
	if(ref($vary) || ($vary !~ $VARY_RE)) {
		$self->_warn({ warning => 'language_headers: ignoring an invalid vary value' });
		$vary = '';
	}
	my @fields = grep { length } split(/[\s,]+/, $vary);
	unless(grep { ($_ eq '*') || (lc($_) eq lc($VARY_FIELD)) } @fields) {
		push @fields, $VARY_FIELD;
	}
	push @headers, 'Vary' => join(', ', @fields);

	return \@headers;
}

# -- _find_language ---------------------------------------------------------
# Purpose:      Populate _slanguage, _rlanguage, _sublanguage, and the
#               various code fields by working through the detection pipeline:
#               Accept-Language header -> I18N::AcceptLanguage -> IP country.
# Entry:        $self->{_slanguage} must be undef (guards repeated calls).
# Exit:         $self->{_slanguage} is set to a language name or 'Unknown'.
# Side Effects: Populates _rlanguage, _sublanguage, *_code_alpha2 fields.
# Major premise: Afterwards _slanguage is true: a name or $UNKNOWN.
# Minor premise: A header, a locale, a lang= value or nothing.
# Impossible: An IP look-up when dont_use_ip is set.
sub _find_language
{
	my $self = shift;
	# Called by every language accessor; the evals and file tests below must
	# not change the caller's $@ or $!
	local ($@, $!);

	$self->_trace('Entered _find_language');

	# Nothing left over, say from a cache entry holding only some of the
	# fields, may be mixed with what is about to be worked out
	delete @{$self}{@LANGUAGE_FIELDS};
	$self->{_rlanguage} = $UNKNOWN;
	$self->{_slanguage} = $UNKNOWN;

	my $http_accept_language = $self->_what_language();

	if(defined($http_accept_language) && ($http_accept_language =~ $WEIGHT_RE)) {
		$http_accept_language = _acceptable_tags($http_accept_language);
		$self->_debug('Accept-Language after dropping unacceptable tags: ', $http_accept_language // '(none)');
	}

	if(defined($http_accept_language)) {
		$self->_debug(
			"language wanted: $http_accept_language, "
			. 'languages supported: '
			. join(', ', @{$self->{_supported}})
		);

		# Normalise the deprecated en-uk tag that some browsers send, wherever
		# it is in the list (not only when it is the whole header)
		my $sent = $http_accept_language;
		if($http_accept_language =~ s/(?<![A-Za-z0-9-])\Q$DEPRECATED_EN_UK\E(?![A-Za-z0-9-])/$CANONICAL_EN_GB/gi) {
			$self->_warn({ warning => "Resetting country code to GB for $sent" });
		}

		# Run the header through the Accept-Language resolver
		my ($l, $requested_sublanguage) =
			$self->_accept_language_match($http_accept_language);

		# Resolve the matched code to a full language/sublanguage
		if($l) {
			return if $self->_resolve_match($l, $requested_sublanguage, $http_accept_language);
		} elsif($http_accept_language =~ /;/) {
			# e.g. de-DE,de;q=0.9,en-US;q=0.8 and we support none of those
			$self->_notice(
				__PACKAGE__, ': ', __LINE__,
				": couldn't honour HTTP_ACCEPT_LANGUAGE=$http_accept_language,"
				. ' supported languages are: '
				. join(',', @{$self->{_supported}})
			);
		}

		# Last-chance: 2-char or xx-xx header where we have no match
		if(
			((!$self->{_rlanguage}) || ($self->{_rlanguage} eq $UNKNOWN))
			&& ((length($http_accept_language) == 2) || ($http_accept_language =~ /\A..-(?:..|[0-9]{3})\z/))
		) {
			$self->{_rlanguage} = $self->_code2language($http_accept_language) || $UNKNOWN;
		}
		$self->{_slanguage} = $UNKNOWN;
	}

	return if $self->{_dont_use_ip};

	# Fall back to the official language of the visitor's country
	$self->_find_language_from_ip($http_accept_language);
}

# -- _parse_weight ----------------------------------------------------------
# Purpose:      Split one entry of an Accept-Language header into its range
#               and its weight.  The only reading of "q=" in the module.
# Entry:        $entry -- the text between two commas.
# Exit:         ($range, $q): $range without outer white space, maybe empty;
#               $q is 1 when no weight is given, the number given (0 means
#               "not acceptable"), or undef when what follows "q=" is not a
#               qvalue of RFC 7231 section 5.3.1.
# Major premise: The weight is the last thing in an entry, and "q" may be in
#	either case.
# Minor premise: There is a weight or there is not.
# Conclusion: everything after the first "q=" must be a qvalue, so a second
#	weight or any other text makes the entry malformed.
# Impossible: A weight below 0 or above 1.
sub _parse_weight
{
	my ($range, $weight) = split($WEIGHT_RE, $_[0], 2);
	$range //= '';
	for my $part ($range, $weight) {
		next unless(defined($part));
		$part =~ s/\A\s++//;
		# The look-behind lets a match start only at the first of a run of
		# spaces, so a long run inside the text is read once, not squared
		$part =~ s/(?<!\s)\s++\z//;
	}

	return ($range, 1) unless(defined($weight));
	return ($range, ($weight =~ $QVALUE_RE) ? $weight + 0 : undef);
}

# -- _acceptable_tags -------------------------------------------------------
# Purpose:      Drop the tags that must not be matched.
# Entry:        $header -- validated Accept-Language value.
# Exit:         The header without them, or undef if none is left.
# Notes:        RFC 7231 section 5.3.1: q=0 means "not acceptable", so
#               "fr;q=0, en;q=0.5" must not choose French.  A q value outside
#               the RFC grammar (0 to 1, at most three decimals: "q=abc",
#               "q=1e309", "q=-1") makes the tag malformed, so it goes too,
#               rather than let I18N::AcceptLanguage guess and warn.
# Major premise: q=0 means "not acceptable" (RFC 7231 5.3.1).
# Minor premise: q may be absent, zero, malformed or good.
# Impossible: A refused tag being matched.
sub _acceptable_tags
{
	my $header = shift;

	my @acceptable;
	for my $tag (split(/\s*,\s*/, $header)) {
		my (undef, $q) = _parse_weight($tag);
		push @acceptable, $tag if($q);	# neither refused (0) nor malformed (undef)
	}
	return @acceptable ? join(',', @acceptable) : undef;
}

# -- _canonical_tag ---------------------------------------------------------
# Purpose:      The usual spelling of a language tag (BCP 47 section 2.1.1):
#               "ZH_hant_tw" is "zh-Hant-TW".
# Entry:        $tag -- matches $RANGE_RE.
# Major premise: A tag has one usual spelling.
# Minor premise: It already matches $RANGE_RE, in any case, with - or _.
# Impossible: Recasing after a single letter subtag; "en-UK" surviving.
sub _canonical_tag
{
	my @subtags = split(/[-_]/, lc(shift));
	my $private;
	for my $subtag (@subtags[1 .. $#subtags]) {
		$private = 1 if(length($subtag) == 1);
		next if($private);
		if(length($subtag) == 2) {
			$subtag = uc($subtag);
		} elsif((length($subtag) == 4) && ($subtag =~ /^[a-z]/)) {
			$subtag = ucfirst($subtag);
		}
	}
	my $rc = join('-', @subtags);
	return (lc($rc) eq $DEPRECATED_EN_UK) ? _canonical_tag($CANONICAL_EN_GB) : $rc;
}

# -- _accept_language_match ------------------------------------------------
# Purpose:      Run I18N::AcceptLanguage strict matching plus two fallback
#               left-to-right scan passes against $self->{_supported}.
# Entry:        $http_accept_language -- validated, untainted Accept-Language value.
# Exit:         Returns ($matched_code, $requested_sublanguage) or (undef, undef).
# Premises:     Only a failed pair scan reaches the plain scan, and a failed
#               pair scan sets no sublanguage, so there is none to clear.
# Side Effects: Logs debug messages.
sub _accept_language_match
{
	my ($self, $http_accept_language) = @_;

	my $i18n = I18N::AcceptLanguage->new(debug => $self->{_debug}, strict => 1);
	my $l;
	{
		# Suppress I18N::AcceptLanguage's uninitialized-value warnings (RT 74338)
		local $SIG{__WARN__} = _warn_filter(qr/^Use of uninitialized value/);
		$l = $i18n->accepts($http_accept_language, $self->{_supported});
	}

	# I18N-AcceptLanguage strict mode can return a sublanguage variant when
	# the request contains a sublanguage we don't support; force a retry.
	if($l && ($http_accept_language =~ /-/) && ($http_accept_language !~ /\Q$l\E/i)) {
		$self->_debug('Forcing fallback');
		undef $l;
	}

	my $requested_sublanguage;
	if(!$l) {
		# Sort tokens by q-value once; both scan passes share the ordered list
		my $sorted = $self->_sorted_tokens($http_accept_language);
		# First fallback: scan for xx-yy pairs, try base language xx
		($l, $requested_sublanguage) =
			$self->_scan_sublanguage_pairs($i18n, $sorted);
		if(!$l) {
			# Second fallback: scan plain tokens without sublanguages.
			# No match above means no $requested_sublanguage to clear.
			$l = $self->_scan_plain_tokens($i18n, $sorted);
		}
	}

	return ($l, $requested_sublanguage);
}

# -- _sorted_tokens --------------------------------------------------------
# Purpose:      Parse an Accept-Language header into tokens sorted by
#               descending quality value so fallback scans honour q= priority.
# Entry:        $header -- validated Accept-Language string.
# Exit:         Arrayref of [$language_tag, $quality] pairs, highest q first.
# Major premise: Only an acceptable entry is a candidate.
# Minor premise: _parse_weight() says which are: q above 0.
# Impossible: A refused or malformed entry being returned.
sub _sorted_tokens
{
	my ($self, $header) = @_;
	my @tokens;
	for my $token (split /,/, $header) {
		my ($range, $q) = _parse_weight($token);
		push @tokens, [$range, $q] if($q && length($range));
	}
	return [sort { $b->[1] <=> $a->[1] } @tokens];
}

# -- _scan_sublanguage_pairs -----------------------------------------------
# Purpose:      Walk q-sorted tokens looking for xx-yy pairs; try accepting
#               the base language xx from the supported list.
# Entry:        $i18n -- I18N::AcceptLanguage instance;
#               $sorted -- arrayref from _sorted_tokens.
# Exit:         ($matched_code, $sublanguage_code) or (undef, undef).
# Side Effects: Debug logging.
# Major premise: A regional choice also accepts its base language.
# Minor premise: Tokens arrive best first.
# Impossible: A hyphenated base being returned.
sub _scan_sublanguage_pairs
{
	my ($self, $i18n, $sorted) = @_;

	$self->_debug(__PACKAGE__, ': ', __LINE__, ': scan q-sorted tokens for xx-yy pairs');
	for my $entry (@{$sorted}) {
		my ($tag) = @{$entry};
		next unless $tag =~ /\A(..)-(..|[0-9]{3}|[A-Za-z]{3})\z/;
		my ($base, $sub) = ($1, $2);
		# Three letters may be something else, such as "zh-yue"
		next if(($sub =~ /^[A-Za-z]{3}\z/) && !defined($self->_region_name($sub)));
		$self->_debug(__PACKAGE__, ': ', __LINE__, ": see if $base is supported");
		if($i18n->accepts($base, $self->{_supported})) {
			$self->_debug("Fallback to $base as sublanguage $sub is not supported");
			return ($base, $sub);
		}
	}
	return (undef, undef);
}

# -- _scan_plain_tokens ----------------------------------------------------
# Purpose:      Walk q-sorted tokens that have no sublanguage suffix and try
#               accepting each against the supported list.
# Entry:        $i18n -- I18N::AcceptLanguage instance;
#               $sorted -- arrayref from _sorted_tokens.
# Exit:         Matched code string, or undef.
# Side Effects: Debug logging.
# Major premise: Pairs were tried before this scan.
# Minor premise: Tokens arrive best first.
# Impossible: An xx-yy token being matched here.
sub _scan_plain_tokens
{
	my ($self, $i18n, $sorted) = @_;

	$self->_debug(__PACKAGE__, ': ', __LINE__, ': scan q-sorted tokens for plain alternatives');
	for my $entry (@{$sorted}) {
		my ($tag) = @{$entry};
		next if $tag =~ /^..-../;    # already tried in the pair scan
		$self->_debug(__PACKAGE__, ': ', __LINE__, ": see if $tag is supported");
		if($i18n->accepts($tag, $self->{_supported})) {
			$self->_debug("Fallback to $tag as best alternative");
			return $tag;
		}
	}
	return;
}

# -- _resolve_match --------------------------------------------------------
# Purpose:      Given a matched code $l (possibly xx or xx-yy), populate all
#               of _slanguage, _rlanguage, _sublanguage and their code fields.
# Entry:        $l -- 2-char or xx-yy language code; $requested_sublanguage --
#               2-char variety code or undef; $http_accept_language -- full header.
# Exit:         Returns true (1) if the caller should return immediately.
# Premises:     $l is xx-yy or it is not; the first case returns at once, so
#               the second needs no "else".
# Side Effects: Mutates $self->{_slanguage}, _rlanguage, _sublanguage, etc.
sub _resolve_match
{
	my ($self, $l, $requested_sublanguage, $http_accept_language) = @_;

	$self->_debug("l: $l");

	# Base-language match (e.g. 'en') -- no sublanguage component
	return $self->_resolve_base_match($l, $requested_sublanguage, $http_accept_language) if($l !~ /^..-../);

	# Sublanguage match (e.g. 'en-gb') -- resolve both language and variant
	return 0 unless($l =~ /(.+)-(..|[0-9]{3}|[A-Za-z]{3})\z/);
	return $self->_resolve_sublanguage_match($l, $1, $2, $http_accept_language);
}

# -- _resolve_base_match ---------------------------------------------------
# Purpose:      Handle the case where a base-language code matched (no hyphen).
#               Sets _slanguage, _rlanguage; appends sublanguage name to rlanguage
#               when the client requested one we don't support.
# Entry:        $l -- 2-char code; $requested_sublanguage -- optional; $header.
# Exit:         1 to signal caller should return, 0 otherwise.
# Side Effects: Mutates slanguage, rlanguage, slanguage_code_alpha2.
# Major premise: A match needs a language name.
# Minor premise: The code may name none.
# Impossible: Returning 1 with no language name.
sub _resolve_base_match
{
	my ($self, $l, $requested_sublanguage, $header) = @_;

	$self->{_slanguage} = $self->_code2language($l);
	return 0 unless $self->{_slanguage};

	$self->_debug("_slanguage: $self->{_slanguage}");
	$self->{_slanguage_code_alpha2} = $l;
	$self->{_rlanguage}             = $self->{_slanguage};

	# Attempt to name the sublanguage the client actually asked for
	my $sl;
	if($header =~ /..-(..)\z/) {
		$self->_debug($1);
		$sl = $self->_code2country($1);
		$requested_sublanguage //= $1;
	} elsif($header =~ /..-([0-9]{3}|[a-z]{3})\z/aai) {
		my $region = $1;
		$requested_sublanguage //= $region
			if(($region =~ /^[0-9]/) || defined($self->_region_name($region)));
	}

	if($sl) {
		$self->{_rlanguage} .= ' (' . $sl->name() . ')';
	} elsif($requested_sublanguage) {
		if(my $c = $self->_region_name($requested_sublanguage)) {
			$self->{_rlanguage} .= " ($c)";
		} else {
			$self->{_rlanguage} .= " (Unknown: $requested_sublanguage)";
		}
	}
	return 1;
}

# -- _resolve_sublanguage_match --------------------------------------------
# Purpose:      Handle the case where the full xx-yy code matched in the
#               supported list.  Resolves the variety name and caches results.
# Entry:        $l -- full code e.g. 'en-gb'; $alpha2 -- 'en'; $variety -- 'gb';
#               $header -- full Accept-Language value.
# Exit:         1 to signal caller should return, 0 otherwise.
# Side Effects: Mutates _slanguage, _rlanguage, _sublanguage and code fields;
#               writes to cache.
sub _resolve_sublanguage_match
{
	my ($self, $l, $alpha2, $variety, $header) = @_;

	# Major premise: language() is a language name or 'Unknown', never undef.
	# Minor premise: only _resolve_match() calls this, with a hyphenated $l,
	#	and only a supported-list entry can be hyphenated (the fallback
	#	scans return a bare code, or a token that is not xx-yy).
	# Conclusion: $l is supported, so it is not asked again; but its base
	#	code may still name no language ("qq-gb"), which is no match.
	#	The base of "sr-Latn-RS" is "sr-Latn": its first subtag names it.
	# Impossible: a sublanguage for a language that has no name.
	my ($primary) = split(/-/, $alpha2);
	my $name = $self->_code2language($primary);
	return 0 unless(defined($name));

	delete $self->{_slanguage};
	$self->{_rlanguage} = $name;
	$self->_debug("_rlanguage: $name");
	$self->_debug("http_accept_language = $header");
	$variety = lc($variety);

	$self->_get_closest($alpha2, $alpha2);
	$self->_debug("Find the country code for $variety");

	my ($from_cache, $language_name, $db_error);
	my $is_alpha2 = (length($variety) == 2);
	if($self->{_cache} && $is_alpha2) {
		$from_cache = $self->_cache_get_valid($CACHE_NS . "variety:$variety", $NAME_CODE_RE);
	}

	if(!$is_alpha2) {
		# "419" or "arg": not in Locale::Object's two-letter table
		$language_name = $self->_region_name($variety);
	} elsif(defined($from_cache)) {
		$self->_debug("$variety is in cache as $from_cache");
		# Cache stores "countryname=langcode" (e.g. "United Kingdom=en").
		# Splitting on = gives the country name as the first field.
		($language_name) = split(/=/, $from_cache);
		# $NAME_CODE_RE has refused an entry with an empty name, such as "=en"
	} elsif($_locale_object_db_ok // 1) {
		# Locale::Object's SQLite database is absent on some Windows
		# installations; the sentinel avoids repeated failed new() calls.
		# Keep the error in a lexical: $@ itself may still hold an
		# unrelated error from the caller when this branch is skipped.
		eval {
			my $db = Locale::Object::DB->new();
			my @results = @{$db->lookup(
				table         => 'country',
				result_column => 'name',
				search_column => 'code_alpha2',
				value         => $variety
			)};
			$_locale_object_db_ok = 1;
			if(defined($results[0])) {
				$language_name = $self->_code2countryname($variety);
			} else {
				$self->_debug("Can't find the country code for $variety in Locale::Object::DB");
			}
			1;
		} or $db_error = ($@ || 'unknown error');
		if($db_error) {
			$_locale_object_db_ok = 0
				if $db_error =~ $NO_DATABASE_RE;
			# fall through: $language_name stays undef, caught below
		}
	}

	if($db_error || !defined($language_name)) {
		$self->_warn({ warning => $db_error }) if $db_error;
		# Locale::Object DB may be absent (common on Windows CI); fall back to
		# the short-name table / Locale::Codes before giving up.
		$language_name = $self->_country_short_name($variety);
	}
	if(!defined($language_name)) {
		$self->_debug(__PACKAGE__, ': ', __LINE__, ': setting sublanguage to Unknown');
		$self->{_sublanguage} = $UNKNOWN;
		$self->_warn({ warning => "Can't determine values for $header" });
	} else {
		$self->{_sublanguage} = $language_name;
		$self->_debug('variety name ', $self->{_sublanguage});
		if($self->{_cache} && $is_alpha2 && !defined($from_cache)) {
			# Store "countryname=langcode" so future cache hits return the country
			# name in the first field.  Previously this stored the language name
			# ("English=en" for en-gb) which was wrong -- the cache-hit branch
			# split on = and used the first field as the sublanguage (country) name.
			$self->_debug("Set variety:$variety to $language_name=$self->{_slanguage_code_alpha2}");
			$self->_cache_call($self->{_cache}, 'set',
				$CACHE_NS . "variety:$variety",
				"$language_name=$self->{_slanguage_code_alpha2}",
				$CACHE_TTL_LONG
			);
		}
	}

	# Every path above leaves _sublanguage defined: a name or 'Unknown'
	$self->{_rlanguage} = "$self->{_slanguage} ($self->{_sublanguage})";
	$self->{_sublanguage_code} = $variety;
	$self->{_sublanguage_code_alpha2} = $variety if(length($variety) == 2);
	return 1;
}

# -- _find_language_from_ip ------------------------------------------------
# Purpose:      Fall back to the visitor's IP country when the Accept-Language
#               header produced no usable match.  Looks up the official language
#               of the country and checks it against the supported list.
# Entry:        $http_accept_language -- may be undef if no header was present.
# Exit:         Mutates _slanguage, _rlanguage via _get_closest if a match found.
# Side Effects: Calls country(); may write to cache.
sub _find_language_from_ip
{
	# Major premise: _what_language() gives a value matching $ACCEPT_LANG_RE
	#	or a tag from _locale_tag(); neither can hold "_".
	# Conclusion: an "xx_YY" region cannot reach here and is not looked for.
	# Also impossible: a cache write with no language name, and the text
	#	before " (...)" being equal to the whole of that text.
	my ($self, $http_accept_language) = @_;

	my $country = $self->country();

	# If country() returned nothing, try to derive from the locale's territory
	# (_what_language gives LANG=fr_FR.UTF-8 as "fr-FR").  Only a locale's
	# hyphen counts: a header's "fr-CA" is the reader's language, not where
	# they are, and was never read as a country.
	if(!defined($country) && (my $c = $self->_what_language())) {
		if($self->{_what_language_from_locale} && ($c =~ /^[A-Za-z]{2,3}-([A-Za-z]{2})\z/)) {
			$country = $1;
		} elsif($c =~ /\A(..)\z/) {
			$country = $1;
		}
	}
	return unless defined $country;

	$self->_debug("country: $country");

	my ($language_name, $language_code2, $from_cache);
	if($self->{_cache}) {
		$from_cache = $self->_cache_get_valid($CACHE_NS . 'language_name:' . $country, $NAME_CODE_RE);
	}

	if($from_cache) {
		$self->_debug("$country is in cache as $from_cache");
		($language_name, $language_code2) = split(/=/, $from_cache);
	} else {
		my $l = $self->_code2country(uc($country));
		if($l) {
			$l = ($l->languages_official)[0];
			if(defined $l) {
				$language_name  = $l->name;
				$language_code2 = $l->code_alpha2;
				$self->_debug("Official language: $language_name") if $language_name;
			}
		}
	}

	return unless $language_name;

	# REMOTE_ADDR is absent when the country came from LANG (command-line use)
	my $ip = $self->_env()->{'REMOTE_ADDR'} // '(none)';

	if((!defined($self->{_rlanguage})) || ($self->{_rlanguage} eq $UNKNOWN)) {
		$self->{_rlanguage} = $language_name;
	}

	unless((exists $self->{_slanguage}) && ($self->{_slanguage} ne $UNKNOWN)) {
		my $code;

		if($language_code2 && !defined($http_accept_language)) {
			# Fast-path for search engines that hit with no Accept-Language
			$self->_debug("Fast assign to $language_code2");
			$code = $language_code2;
		} else {
			$self->_debug("Call language2code on $self->{_rlanguage}");
			$code = Locale::Language::language2code($self->{_rlanguage});

			unless($code) {
				if($http_accept_language && ($http_accept_language ne $self->{_rlanguage})) {
					$self->_debug("Call language2code on $http_accept_language");
					$code = Locale::Language::language2code($http_accept_language);
				}
				unless($code) {
					# Norwegian (Nynorsk) -- strip the parenthetical qualifier
					if($self->{_rlanguage} =~ /(.+)\s\(.+/) {
						$self->_debug("Call language2code on $1");
						$code = Locale::Language::language2code($1);
					}
					unless($code) {
						$self->_warn({
							warning => "Can't determine code from IP $ip for requested language $self->{_rlanguage}"
						});
					}
				}
			}
		}

		if($code) {
			# No "no match" case: _slanguage was $UNKNOWN on entry and
			# stays that way if the language is not supported
			$self->_get_closest($code, $language_code2);
			$self->_debug('language set to ', $self->{_slanguage} // $UNKNOWN, ", code set to $code");
		}

		# Premise: a lone tag such as "de" leaves the requested language
		# in _rlanguage, and that was tried above.  Conclusion: the
		# country's own language has still to be tried.
		if((($self->{_slanguage} // $UNKNOWN) eq $UNKNOWN) && $language_code2 && ($self->{_rlanguage} ne $language_name)) {
			$self->_get_closest($language_code2, $language_code2, $language_name);
		}
	}

	if(!defined($self->{_slanguage_code_alpha2})) {
		$self->_debug("Can't determine slanguage_code_alpha2");
	} elsif(!defined($from_cache) && $self->{_cache}) {
		$self->_debug("Set $country to $language_name=$self->{_slanguage_code_alpha2}");
		$self->_cache_call($self->{_cache}, 'set',
			$CACHE_NS . 'language_name:' . $country,
			"$language_name=$self->{_slanguage_code_alpha2}",
			$CACHE_TTL_LONG
		);
	}
}

# -- _get_closest ---------------------------------------------------------
# Purpose:      If $language_string matches the base language of any supported
#               entry, set _slanguage and _slanguage_code_alpha2.
# Entry:        $language_string -- base code e.g. 'en'; $alpha2 -- same or variant.
# Exit:         Mutates _slanguage and _slanguage_code_alpha2 on match.
# Major premise: Only a supported base language is chosen.
# Minor premise: The code is in the list or not.
# Impossible: Any change when it is not.
sub _get_closest
{
	my ($self, $language_string, $alpha2, $name) = @_;

	# Map each supported entry to its base language code
	my %base_languages =
		map { /^(.+)-/ ? ($1 => $_) : ($_ => $_) } @{$self->{_supported}};

	if(exists $base_languages{$language_string}) {
		$self->{_slanguage}             = $name // $self->{_rlanguage};
		$self->{_slanguage_code_alpha2} = $alpha2;
	}
}

# -- _what_language --------------------------------------------------------
# Purpose:      Return the raw (validated, untainted) Accept-Language string,
#               consulting in priority order: cached value, CGI lang= param,
#               HTTP_ACCEPT_LANGUAGE env var, LANG env var (local/debug mode).
# Entry:        May be called as a class method (no $self->{...} access) or
#               as an object method.
# Exit:         A validated language string, or undef if nothing available.
# Side Effects: Caches result in $self->{_what_language} on object calls.
# Major premise: What it returns is validated and untainted.
# Minor premise: lang=, then the header, then the first set locale variable.
# Impossible: A later locale variable being read after one that is set; "_"
#	or CR or LF in the answer.
sub _what_language {
	my ($self, $env) = @_;
	$env ||= ref($self) ? $self->_env() : \%ENV;	# class call: from new()

	if(ref($self)) {
		$self->_trace('Entered _what_language');
		if(defined($self->{_what_language})) {
			$self->_trace('_what_language: returning cached value: ', $self->{_what_language});
			return $self->{_what_language};
		}
		if(my $info = $self->{_info}) {
			if(my $rc = _info_lang($info, $self)) {
				$self->_trace("_what_language set language to $rc from the lang argument");
				return $self->{_what_language} = $rc;
			}
		}
	}

	if(my $raw_lang = $env->{'HTTP_ACCEPT_LANGUAGE'}) {
		# Validate and untaint -- RFC 7231 section 5.3.5 character set plus * wildcard.
		# Spaces and tabs only, not \s: CR and LF would carry header, log-line
		# and Memcached-command injection into the cache key and messages.
		if($raw_lang =~ $ACCEPT_LANG_RE) {
			my $rc = $1;    # untainted
			if(ref($self)) {
				return $self->{_what_language} = $rc;
			}
			return $rc;
		} elsif(ref($self)) {
			$self->_warn({ warning => 'HTTP_ACCEPT_LANGUAGE contains invalid characters; ignoring' });
		}
	}

	# Running locally (the command line) - derive from the system locale.
	# POSIX takes the language of messages from LC_ALL, then LC_MESSAGES,
	# then LANG: the first that is set and not empty decides, even when it
	# names no language (LC_ALL=C), so a later one is not consulted.
	for my $var (@LOCALE_VARS) {
		my $locale = $env->{$var};
		next unless defined($locale) && length($locale);

		# The same untainting discipline as HTTP_ACCEPT_LANGUAGE: only the
		# characters of a POSIX locale name (e.g. "en_US.UTF-8",
		# "sr_RS@latin", "ja").  Anything else is malformed or an injection
		# attempt, and is ignored with a warning.
		unless($locale =~ $LOCALE_RE) {
			$self->_warn({ warning => "$var contains invalid characters; ignoring" }) if(ref($self));
			return;
		}

		# A locale is not a language tag, and what follows matches tags:
		# "en_US.UTF-8" read as one names no language at all.  So pass on the
		# tag the locale stands for, "en-US".  "C" and "POSIX" name none.
		my $tag = _locale_tag($1);
		return unless defined($tag);
		if(ref($self)) {
			$self->_trace("_what_language set language to $tag from $var");
			$self->{_what_language_from_locale} = 1;
			return $self->{_what_language} = $tag;
		}
		return $tag;
	}
	return;
}

# -- _locale_tag -----------------------------------------------------------
# Purpose:      The language tag a POSIX locale name stands for.
# Entry:        $locale -- an untainted locale name ("en_US.UTF-8", "de_DE@euro",
#               "fr", "C").
# Exit:         "en-US", "de-DE", "fr"; undef for a name that is not a
#               language ("C", "POSIX", "C.UTF-8").
# Major premise: A locale is not a language tag.
# Minor premise: language[_territory][.codeset][@modifier].
# Impossible: A tag for "C" or "POSIX".
sub _locale_tag
{
	my $locale = $_[0];

	return undef unless(defined($locale) && ($locale =~ $LOCALE_TAG_RE));
	return defined($2) ? "$1-$2" : $1;
}

=head2 country

Returns the two-letter country code (ISO 3166-1) of the visitor,
in lower case, for example C<'us'>, C<'gb'> or C<'fr'>.

Returns C<undef> when the country cannot be found, for example when
C<REMOTE_ADDR> is not set, is not a valid IP address, or is a private
(C<192.168.1.1>) or loopback (C<127.0.0.1>) address.

In one special case it returns the string C<'Unknown'>:
when a source says the address is in the European Union (C<EU>),
which is not a country.

Two answers are corrected: C<hk> (Hong Kong) is returned as C<cn>, and a Whois
record that says C<US> with the state C<PR> is returned as C<pr> (Puerto Rico
has its own country code; RT#131347).

See L</Finding the country> for the order in which the sources are tried.
If you have no GeoIP2 / GeoLite2 database and none of L<IP::Country>,
L<Geo::IP> or L<Geo::IPfree> installed,
every look-up goes over the network, so please use a C<cache> (see L</new>).

The answer is remembered, so a second call on the same object is fast.

The web services asked are set by the C<geo_providers> argument of L</new>.
They need L<LWP::Simple::WithCache> and L<JSON::Parse>.
An C<XX> answer ("not known") is treated as no answer.
Earlier versions asked geoplugin.net, which no longer has a free tier.

Legacy MaxMind F<GeoIP.dat> databases, as used by L<Geo::IP>, are no
longer updated (Debian's C<geoip-database> package is frozen at
2019-12-24), so they can give the wrong country for addresses that
have been reallocated since then.
A MaxMind GeoLite2 database is free (it needs a MaxMind account), is
updated twice a week, and is used before any other local database.
Install L<IP::Geolocation::MMDB> or L<MaxMind::DB::Reader> to read it,
and keep it up to date with MaxMind's C<geoipupdate> program,
which writes it to F</var/lib/GeoIP> on Debian and Ubuntu.

=head3 API SPECIFICATION

=head4 Input

    {}

=head4 Output

    {
        type     => 'string',
        matches  => qr/^(?:[a-z][a-z]|Unknown)$/,
        optional => 1,
    }

=head4 Domains

No arguments. The request is the input:

    Input                Valid                         Invalid and the result
    -------------------  ----------------------------  ----------------------
    GEOIP_COUNTRY_CODE,  exactly two of A-Z;           ignored with a warning
    HTTP_CF_IPCOUNTRY    HTTP_CF_IPCOUNTRY=XX means
                         "not known"
    REMOTE_ADDR, public  IPv4 with each part 0 to      undef with a warning
                         255, IPv6, or ::ffff:a.b.c.d
    REMOTE_ADDR, local   10/8, 172.16/12,
                         192.168/16, 127/8, ::1,
                         fc00::/7: undef, no warning

=head3 EXAMPLE

    # Behind Apache mod_geoip: no IP look-up is needed
    local $ENV{GEOIP_COUNTRY_CODE} = 'DE';
    my $l = CGI::Lingua->new(supported => ['en']);
    print $l->country();   # "de"

    # From the IP address (the answer depends on your geo database)
    local $ENV{REMOTE_ADDR} = '8.8.8.8';
    my $l = CGI::Lingua->new(supported => ['en']);
    print $l->country() // 'not known';   # "us"

=head3 MESSAGES

These are warnings. C<country()> does not die.

    "GEOIP_COUNTRY_CODE contains an invalid country code; ignoring"
    "HTTP_CF_IPCOUNTRY contains an invalid country code; ignoring"
    "X.X.X.X isn't a valid IP address"
    "cache contains a numeric country: N"
    "IP matches to a numeric country"
    "... returned unparseable JSON: ..." (naming the web service)
    "Discarding malformed country code '...'"
    "... lookup failed: ..." (naming the web service)
    "Cache get failed: ...", "Cache set failed: ...", "Cache remove failed: ..."
    "Discarding malformed cache entry for ..."
    "Can't open ... with Geo::IP; not using it"
    "Can't open ... with IP::Geolocation::MMDB or MaxMind::DB::Reader; not using it"

These are debug messages, sent only to the logger:

    "Can't determine country from LAN connection X"
    "Can't determine country from loopback connection X"

=head3 PSEUDOCODE

    1. Return the remembered answer if there is one
    2. Check GEOIP_COUNTRY_CODE env var (mod_geoip); validate /^[A-Z]{2}\z/
    3. Check HTTP_CF_IPCOUNTRY (Cloudflare); skip 'XX'; validate /^[A-Z]{2}\z/
    4. Untaint and validate REMOTE_ADDR; return undef if absent or invalid;
       change ::ffff:a.b.c.d into a.b.c.d
    5. Skip private and loopback IPs (return undef)
    6. Check CHI cache; return cached value if present
    7. Try a GeoIP2 / GeoLite2 .mmdb file from @GEOIP2_MMDB (local DB,
       read with IP::Geolocation::MMDB or MaxMind::DB::Reader)
    8. Try IP::Country::Fast (local DB)
    9. Try Geo::IP (local DB)
    10. Try Geo::IPfree (local DB, skip $BROKEN_GEOIPFREE)
    11. Try each of geo_providers in turn (LWP::Simple::WithCache
        and JSON::Parse)
    12. Last resort: Net::Whois::IP then Net::Whois::IANA
    13. Sanitise: discard numeric, normalise HK->CN, handle EU special case,
        discard anything that is not two lower-case letters
    14. Store in CHI cache; return result

=cut

# Major premise: The answer is undef, two lower case letters or $UNKNOWN.
# Minor premise: Headers, the cache, local databases, the web and Whois, in
#	that order.
# Impossible: A look-up for a private or loopback address; a numeric or
#	malformed code.
sub country {
	my $self = shift;
	local ($@, $!);	# evals and lazy requires below must not leak to the caller

	$self->_trace(__PACKAGE__, ': Entered country()');

	# Return cached result immediately if a previous call already resolved it.
	# Note: undef results (private/loopback IPs) are NOT cached here because
	# country() reads REMOTE_ADDR at call time, not construction time; caching
	# undef would give wrong answers if REMOTE_ADDR changes between calls on
	# the same object (the documented lazy-read design).  See LIMITATIONS.
	if($self->{_country}) {
		$self->_trace('quick return: ', $self->{_country});
		return $self->{_country};
	}

	my $env = $self->_env();

	# mod_geoip: validate against ISO 3166-1 alpha-2 before trusting
	if(defined($env->{'GEOIP_COUNTRY_CODE'})) {
		if($env->{'GEOIP_COUNTRY_CODE'} =~ $HEADER_COUNTRY_RE) {
			$self->{_country} = lc($1);
			return $self->{_country};
		} else {
			$self->_warn({ warning => 'GEOIP_COUNTRY_CODE contains an invalid country code; ignoring' });
		}
	}

	# Cloudflare: 'XX' means Cloudflare couldn't determine country -- skip it
	if(($env->{'HTTP_CF_IPCOUNTRY'}) && ($env->{'HTTP_CF_IPCOUNTRY'} ne 'XX')) {
		if($env->{'HTTP_CF_IPCOUNTRY'} =~ $HEADER_COUNTRY_RE) {
			$self->{_country} = lc($1);
			return $self->{_country};
		} else {
			$self->_warn({ warning => 'HTTP_CF_IPCOUNTRY contains an invalid country code; ignoring' });
		}
	}

	my $raw_ip = $env->{'REMOTE_ADDR'};
	return undef unless defined $raw_ip;

	# Validate and untaint the IP address before passing to any geo module
	my $ip = _untaint_ip($raw_ip);
	unless(defined($ip)) {
		$self->_warn({ warning => _printable($raw_ip) . " isn't a valid IP address" });
		return undef;
	}

	# Data::Validate::IP depends on NetAddr::IP, which fails to build on Windows
	# (NetAddr::IP::UtilPP::mask4to6 bad-argument error).  Try to load it once;
	# on failure install pure-Perl aliases for the four bare function names used
	# below so the rest of the function is unchanged on both platforms.
	# Import only those four: a plain import() installs all 29 of the module's
	# exports here, where they would become methods of every object.
	if(!defined($_have_dvip)) {
		local $SIG{__DIE__};
		if(eval { require Data::Validate::IP; Data::Validate::IP->import(qw(is_ipv4 is_ipv6 is_private_ip is_loopback_ip)); 1 }) {
			$_have_dvip = 1;
		} else {
			$_have_dvip = 0;
			no warnings 'redefine';
			*CGI::Lingua::is_ipv4       = \&_is_ipv4;
			*CGI::Lingua::is_ipv6       = \&_is_ipv6;
			*CGI::Lingua::is_private_ip  = \&_is_private_ip;
			*CGI::Lingua::is_loopback_ip = \&_is_loopback_ip;
		}
	}

	if(!is_ipv4($ip)) {
		$self->_debug("$ip isn't IPv4. Is it IPv6?");
		if($ip eq '::1') {
			$ip = '127.0.0.1';    # normalise loopback
		} elsif($ip =~ /\A::ffff:(\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3})\z/aai) {
			$ip = $1;             # normalise IPv4-mapped IPv6 (::ffff:a.b.c.d) to plain IPv4
			# \d{1,3} matches 0-999; validate range before geo lookups because
			# some inet_aton implementations wrap out-of-range octets modulo 256,
			# turning 999.999.999.999 into a real routable address.
			unless(is_ipv4($ip)) {
				$self->_warn({ warning => "$ip isn't a valid IP address" });
				return undef;
			}
		} elsif(!is_ipv6($ip)) {
			$self->_warn({ warning => "$ip isn't a valid IP address" });
			return undef;
		}
	}
	if(is_private_ip($ip)) {
		$self->_debug("Can't determine country from LAN connection $ip");
		return undef;
	}
	if(is_loopback_ip($ip)) {
		$self->_debug("Can't determine country from loopback connection $ip");
		return undef;
	}

	# Cache look-up -- skip for LAN/loopback (already returned above)
	if($self->{_cache}) {
		$self->{_country} = $self->_cache_call($self->{_cache}, 'get', $CACHE_NS . "country:$ip");
		if(defined($self->{_country})) {
			if(!ref($self->{_country}) && ($self->{_country} !~ /\D/)) {
				$self->_warn({ warning => 'cache contains a numeric country: ' . $self->{_country} });
				$self->_cache_call($self->{_cache}, 'remove', $CACHE_NS . "country:$ip");
				delete $self->{_country};
			} elsif(ref($self->{_country}) || ($self->{_country} !~ $COUNTRY_RE)) {
				# Poisoned entry ("gb<script>", a hashref): same checks as a
				# fresh look-up, or the cache would bypass them
				$self->_warn({ warning => "Discarding malformed cache entry for ${CACHE_NS}country:$ip" });
				$self->_cache_call($self->{_cache}, 'remove', $CACHE_NS . "country:$ip");
				delete $self->{_country};
			} else {
				$self->_debug("Get $ip from cache = $self->{_country}");
				return $self->{_country};
			}
		}
		$self->_debug("$ip isn't in the cache");
	}

	# Try a GeoIP2 / GeoLite2 database first: it is the only local source
	# that is still updated.  The record comes from a file, so check its
	# shape like any other upstream answer.
	if(my $record = $self->_mmdb_record($ip)) {
		my $cc = (ref($record->{country}) eq 'HASH') ? $record->{country}{iso_code} : undef;
		if(defined($cc) && !ref($cc) && ($cc =~ /^([A-Za-z]{2})\z/a)) {
			$self->{_country} = lc($1);
		} else {
			$self->_debug("$ip has no country in the GeoIP2 database");
		}
	}

	# Then IP::Country (fast, local database)
	unless(defined($self->{_country})) {
		if($self->{_have_ipcountry} == $GEO_UNKNOWN) {
			if(eval { require IP::Country::Fast }) {
				# Require the concrete class directly; IP::Country->import() is not needed
				# because IP::Country::Fast->new() is a fully-qualified class method call.
				$self->{_have_ipcountry} = $GEO_PRESENT;
				$self->{_ipcountry}      = IP::Country::Fast->new();
			} else {
				$self->{_have_ipcountry} = $GEO_ABSENT;
			}
		}
		$self->_debug("have_ipcountry $self->{_have_ipcountry}");

		if($self->{_have_ipcountry}) {
			$self->{_country} = $self->{_ipcountry}->inet_atocc($ip);
			if($self->{_country}) {
				$self->{_country} = lc($self->{_country});
			} elsif(is_ipv4($ip)) {
				$self->_debug("$ip is not known by IP::Country");
			}
		}
	}

	# Try Geo::IP if IP::Country gave nothing
	unless(defined($self->{_country})) {
		if($self->{_have_geoip} == $GEO_UNKNOWN) {
			$self->_load_geoip();
		}
		if($self->{_have_geoip} == $GEO_PRESENT) {
			$self->{_country} = $self->{_geoip}->country_code_by_addr($ip);
		}

		# Geo::IPfree has a known-broken entry for $BROKEN_GEOIPFREE
		if(!defined($self->{_country}) && ($ip ne $BROKEN_GEOIPFREE)) {
			if($self->{_have_geoipfree} == $GEO_UNKNOWN) {
				eval { require Geo::IPfree };
				unless($@) {
					# No ->import(): Geo::IPfree uses only OO (->LookUp); the old
					# Geo::IPfree::IP->import() call was a wrong package and could
					# clobber Test::Mockingbird mocks on some versions.
					$self->{_have_geoipfree} = $GEO_PRESENT;
					$self->{_geoipfree}      = Geo::IPfree->new();
				} else {
					$self->{_have_geoipfree} = $GEO_ABSENT;
				}
			}
			if($self->{_have_geoipfree} == $GEO_PRESENT) {
				if(my $country = ($self->{_geoipfree}->LookUp($ip))[0]) {
					$self->{_country} = lc($country);
				}
			}
		}
	}

	# A local database may say "0" or "": that is no answer.  Nor is "eu",
	# which is not a country.
	delete $self->{_country} if(!$self->{_country} || ($self->{_country} eq 'eu'));

	# Then the web services, in the order of geo_providers
	unless($self->{_country}) {
		$self->_resolve_country_via_web($ip);
	}

	# Last resort: Whois
	unless($self->{_country}) {
		$self->_resolve_country_via_whois($ip);
	}

	# Sanitise and normalise whatever we found.
	# Major premise: the answer is two lower-case letters or 'Unknown', the
	#	same $COUNTRY_RE that a cached answer must pass.
	# Minor premise: a value with a non-digit keeps it through lc(), and
	#	'cn' and 'Unknown' are not numbers.
	# Conclusion: once the numeric test has passed, the value cannot become
	#	numeric or false, so neither is tested again.
	if($self->{_country}) {
		if($self->{_country} !~ /\D/) {
			$self->_warn({ warning => 'IP matches to a numeric country' });
			delete $self->{_country};
		} else {
			$self->{_country} = lc($self->{_country});

			# Legacy mappings
			if($self->{_country} eq 'hk') {
				$self->{_country} = 'cn';    # HK is no longer a separate country in Whois
			} elsif($self->{_country} eq 'eu') {
				$self->_handle_eu_country($ip);
			}

			if($self->{_country} !~ $COUNTRY_RE) {
				# Guards against Whois CRLF injection leftovers ("gbx-header: evil")
				# and XSS payloads in JSON API responses ("gb<script>...</script>").
				$self->_warn({ warning => "Discarding malformed country code '" . _printable($self->{_country}) . "'" });
				delete $self->{_country};
			} elsif($self->{_cache}) {
				$self->_debug("Set $ip to $self->{_country}");
				$self->_cache_call($self->{_cache}, 'set',
					$CACHE_NS . "country:$ip",
					$self->{_country},
					$CACHE_TTL_SHORT
				);
			}
		}
	}

	return $self->{_country};
}

# -- _resolve_country_via_web ----------------------------------------------
# Purpose:      Ask each of the geo_providers until one names a country.
# Entry:        $ip -- validated, untainted IP string.
# Exit:         Sets $self->{_country} if a provider gave a two-letter code.
# Side Effects: Network I/O; warns about a failed or junk answer.
# Major premise: A junk answer must not stop the next source.
# Minor premise: Each provider answers, fails or answers badly.
# Impossible: _country being set to anything but two letters.
sub _resolve_country_via_web
{
	my ($self, $ip) = @_;

	my @providers = @{$self->{_geo_providers}};
	return unless(@providers);
	return unless(eval { local $SIG{__DIE__}; require LWP::Simple::WithCache; require JSON::Parse; 1 });

	# LWP::Simple's user agent is shared with the whole program, so the
	# timeout is only ours until this sub returns.  Checked again because the
	# value can be changed after new().
	no warnings 'once';
	local $LWP::Simple::ua->{'timeout'} = _check_timeout($self->{'timeout'}, $self->{'logger'});

	for my $provider (@providers) {
		my $name = $provider->{name};
		(my $url = $provider->{url}) =~ s/\{ip\}/$ip/g;
		$self->_debug("Look up $ip on $name");

		# A timeout or connection error must not take down the request;
		# try the next source instead
		my $data = eval { local $SIG{__DIE__}; LWP::Simple::WithCache::get($url) };
		$self->_warn({ warning => "$name lookup failed: $@" }) if $@;
		next unless($data);

		my $cc;
		eval { local $SIG{__DIE__}; $cc = JSON::Parse::parse_json($data)->{$provider->{field}} };
		$self->_warn({ warning => "$name returned unparseable JSON: $@" }) if $@;
		next unless(defined($cc));

		# Check the answer now rather than at the end of country(): a junk
		# value (an object, "GB<script>") is true, so it would stop the
		# fallbacks and then be thrown away, leaving no country at all.
		# "XX" is how Cloudflare says it does not know.
		if(!ref($cc) && ($cc =~ /^([A-Za-z]{2})\z/a)) {
			next if(uc($1) eq 'XX');
			$self->{_country} = $1;
			return;
		}
		if(!ref($cc) && length($cc) && ($cc !~ /\D/)) {
			$self->_warn({ warning => 'IP matches to a numeric country' });
		} elsif(ref($cc) || length($cc)) {
			$self->_warn({ warning => q{Discarding malformed country code '} . _printable(lc($cc)) . q{'} });
		}
	}
	return;
}

# -- _resolve_country_via_whois ---------------------------------------------
# Purpose:      Attempt Net::Whois::IP then Net::Whois::IANA as a last resort.
# Entry:        $ip -- validated, untainted IP string.
# Exit:         Sets $self->{_country} if a result was found.
# Side Effects: Network I/O; logs debug messages.
# Premises:     An answer is used only if the query lived and gave a hash;
#               undef is not a hash, so definedness is not tested apart.
sub _resolve_country_via_whois
{
	my ($self, $ip) = @_;

	$self->_debug("Look up $ip on Whois");

	require Net::Whois::IP;
	# No ->import(): whoisip_query is called fully-qualified, so import is unneeded
	# and on some versions reinstalls the real function, clobbering Test::Mockingbird mocks.

	my $whois;
	eval {
		# Catch connection timeouts by converting Carp::carp into a die
		local $SIG{__WARN__} = sub { die $_[0] };
		$whois = Net::Whois::IP::whoisip_query($ip);
	};

	# De Morgan: not (died or not a hash) is (lived and a hash); undef is not
	# a hash, so it needs no test of its own
	if(!$@ && (ref($whois) eq 'HASH')) {
		if(defined($whois->{Country})) {
			$self->{_country} = $whois->{Country};
		} elsif(defined($whois->{country})) {
			$self->{_country} = $whois->{country};
		}
		if($self->{_country}) {
			if($self->{_country} eq 'EU') {
				delete $self->{_country};
			} elsif(($self->{_country} eq 'US') && defined($whois->{'StateProv'}) && ($whois->{'StateProv'} eq 'PR')) {
				# RT#131347: Puerto Rico is not the US
				$self->{_country} = 'pr';
			}
		}
	}

	if($self->{_country}) {
		$self->_debug("Found $ip on Net::Whois::IP as ", $self->{_country});
		$self->{_country} = _clean_country_code($self->{_country});
		# _clean_country_code returns undef for malformed values (e.g. CRLF
		# injection leftovers); if so, fall through to the IANA look-up.
		return if defined $self->{_country};
		delete $self->{_country};
	}

	$self->_debug("Look up $ip on IANA");

	require Net::Whois::IANA;
	# No ->import(): Net::Whois::IANA->new() is a class method; import not needed.

	# The whole IANA exchange is in one eval: new(), the query and the parse
	# of the answer can all die on a network or protocol error, and this is
	# the last resort, so a failure simply means "no country"
	my $country;
	if(eval {
		local $SIG{__DIE__};
		my $iana = Net::Whois::IANA->new();
		$iana->whois_query(-ip => $ip);
		$country = $iana->country();
		1;
	}) {
		$self->{_country} = $country;
		$self->_debug("IANA reports $ip as ", $self->{_country});
	} else {
		$self->_debug("IANA look-up of $ip failed: $@");
	}

	if($self->{_country}) {
		$self->{_country} = _clean_country_code($self->{_country});
		delete $self->{_country} unless defined $self->{_country};
	}
}

# -- _clean_country_code ---------------------------------------------------
# Purpose:      Strip carriage returns and trailing "#..." comments that some
#               Whois servers append to their country field
#               (e.g. "US\r", "GB # United Kingdom").
# Entry:        $raw -- raw country string from a Whois response.
# Exit:         Cleaned 2-char country code string.
# Major premise: Whois adds CRs and comments to good codes.
# Minor premise: Any string.
# Impossible: An answer that is not two letters.
sub _clean_country_code
{
	my ($raw) = @_;
	return unless defined($raw);
	$raw =~ s/[\r\n]//g;
	# Accept exactly 2 alpha chars, optionally followed by whitespace and a
	# comment (e.g. "GB # United Kingdom").  Anything else (CRLF injection
	# leftovers, embedded headers) returns undef so the caller can discard it
	# rather than propagating a malformed string through the geo pipeline.
	if($raw =~ /\A([A-Za-z]{2})\s*+(?:#.*+)?\z/a) {
		return $1;
	}
	return;
}

# -- _in_baidu_subnet ------------------------------------------------------
# Purpose:      Pure-Perl fallback check for the Baidu IPv4 subnet
#               185.10.104.0/22.  Used when Net::Subnet is absent (e.g. on
#               Windows where its Socket6 dependency fails to build).
# Entry:        $ip -- untainted IPv4 string.
# Exit:         Returns true if $ip is within the /22 block, false otherwise.
# Major premise: Only octets of 0 to 255 make an address.
# Minor premise: Any string.
# Impossible: A wrapped octet falling inside the subnet.
sub _in_baidu_subnet
{
	my $ip = shift;
	return 0 unless defined($ip) && $ip =~ $QUAD_RE;
	# pack('C') wraps octets above 255 (300 becomes 44), which would put a
	# malformed address such as 185.10.104.300 inside the subnet
	return 0 if grep { $_ > 255 } ($1, $2, $3, $4);
	# pack/unpack avoids signed-integer overflow on 32-bit Perl
	# Addresses in the same /22 agree once divided by its 1024 addresses
	my $n   = unpack('N', pack('C4', $1, $2, $3, $4));
	my $net = unpack('N', pack('C4', 185, 10, 104, 0));
	return int($n / 1024) == int($net / 1024);
}

# -- _handle_eu_country ----------------------------------------------------
# Purpose:      Resolve the ambiguous 'eu' country code.  RT-86809 shows that
#               Baidu reports itself as EU when it is actually in CN.  All
#               other 'eu' addresses are logged as Unknown.
# Entry:        $ip -- validated, untainted IP string.
# Exit:         Sets $self->{_country} to 'cn' or 'Unknown'.
# Side Effects: Optionally loads Net::Subnet; writes info log entry.
# Major premise: "eu" is not a country.
# Minor premise: The address is Baidu's or it is not.
# Impossible: _country staying "eu" or being undef.
sub _handle_eu_country
{
	my ($self, $ip) = @_;

	# Prefer Net::Subnet for correctness; fall back to the pure-Perl helper
	# when it is absent (Socket6, its indirect dep, fails to build on Windows).
	my $in_baidu;
	if(eval { require Net::Subnet; Net::Subnet->import(); 1 }) {
		$in_baidu = subnet_matcher($BAIDU_SUBNET)->($ip);
	} else {
		$in_baidu = _in_baidu_subnet($ip);
	}

	if($in_baidu) {
		$self->{_country} = 'cn';
	} else {
		$self->_info("$ip has country of eu");
		$self->{_country} = $UNKNOWN;
	}
}

# -- _load_geoip -----------------------------------------------------------
# Purpose:      Probe for the Geo::IP database file and the Geo::IP module;
#               set _have_geoip and initialise _geoip on success.
# Entry:        _have_geoip must be GEO_UNKNOWN.
# Exit:         _have_geoip set to GEO_PRESENT or GEO_ABSENT.
# Side Effects: Requires Geo::IP; opens GeoIP.dat.
# Major premise: Each database is looked for once per object.
# Minor premise: The file or module may be absent or broken.
# Impossible: GEO_PRESENT without a reader object; the sentinel staying
#	unknown.
sub _load_geoip
{
	my $self = shift;

	# Check for the database file before even trying to load the module
	# (avoids noisy errors on Windows -- CPANTESTERS report 54117bd0)
	my ($dat) = grep { -f $_ && -r _ } @GEOIP_DAT;
	unless(defined($dat)) {
		$self->{_have_geoip} = $GEO_ABSENT;
		return;
	}

	unless(eval { local $SIG{__DIE__}; require Geo::IP; 1 }) {
		$self->{_have_geoip} = $GEO_ABSENT;
		return;
	}

	# No ->import(): Geo::IP->open() is a class method.  GEOIP_STANDARD = 0
	# (the constant cannot be used by name).  A corrupt or truncated file makes
	# open() die or return undef; treat that as no database, rather than let
	# country() call a method on undef later.
	my $geoip = eval { local $SIG{__DIE__}; Geo::IP->open($dat, 0) };
	if(Scalar::Util::blessed($geoip)) {
		$self->{_have_geoip} = $GEO_PRESENT;
		$self->{_geoip}      = $geoip;
	} else {
		$self->_warn({ warning => "Can't open $dat with Geo::IP; not using it" });
		$self->{_have_geoip} = $GEO_ABSENT;
	}
}

# -- _load_mmdb ------------------------------------------------------------
# Purpose:      Find a GeoIP2 / GeoLite2 database in @GEOIP2_MMDB and open it
#               with the first module in @MMDB_READERS that can.
# Entry:        _have_mmdb must be GEO_UNKNOWN.
# Exit:         _have_mmdb set to GEO_PRESENT (and _mmdb to the reader) or
#               GEO_ABSENT.  Warns if a reader is installed but none can open
#               the file (corrupt or truncated download).
# Side Effects: Requires the reader modules; opens the .mmdb file.
# Major premise: Each database is looked for once per object.
# Minor premise: The file or module may be absent or broken.
# Impossible: GEO_PRESENT without a reader object; the sentinel staying
#	unknown.
sub _load_mmdb
{
	my $self = shift;

	$self->{_have_mmdb} = $GEO_ABSENT;

	# Look for the file before loading a module, as _load_geoip() does
	my ($file) = grep { -f $_ && -r _ } @GEOIP2_MMDB;
	return unless defined($file);

	my $have_reader = 0;
	for my $class (@MMDB_READERS) {
		(my $pm = "$class.pm") =~ s{::}{/}g;
		next unless eval { local $SIG{__DIE__}; require $pm; 1 };
		$have_reader = 1;

		# No ->import(): both are used only through new() and methods
		my $reader = eval { local $SIG{__DIE__}; $class->new(file => $file) };
		if(Scalar::Util::blessed($reader)) {
			$self->_debug("Using $file with $class");
			$self->{_have_mmdb} = $GEO_PRESENT;
			$self->{_mmdb}      = $reader;
			return;
		}
	}
	if($have_reader) {
		# Not $@: MaxMind::DB::Reader's message carries a whole stack trace
		$self->_warn({ warning => "Can't open $file with " . join(' or ', @MMDB_READERS) . '; not using it' });
	}
}

# -- _mmdb_record ----------------------------------------------------------
# Purpose:      Look an address up in the GeoIP2 / GeoLite2 database.
# Entry:        $ip, already untainted and validated.
# Exit:         The record (a hashref, e.g. { country => { iso_code => 'GB' },
#               location => { time_zone => 'Europe/London' } }), or undef if
#               there is no database, no record, or the look-up died (an IPv6
#               address in an IPv4-only database dies in IP::Geolocation::MMDB).
# Major premise: A database is only an upstream answer.
# Minor premise: No database, no record, a die or a record.
# Impossible: Anything but a hash reference or undef.
sub _mmdb_record
{
	my ($self, $ip) = @_;

	$self->_load_mmdb() if $self->{_have_mmdb} == $GEO_UNKNOWN;
	return undef unless $self->{_have_mmdb} == $GEO_PRESENT;

	my $record = eval { local $SIG{__DIE__}; $self->{_mmdb}->record_for_address($ip) };
	return (ref($record) eq 'HASH') ? $record : undef;
}

=head2 locale

Returns a L<Locale::Object::Country> object for the visitor's country.
You can use it to find, for example, the currency or the country's name.

HTTP does not send a browser's local settings (such as the currency or the
date format), so this is a B<best guess>. It is not always right.

It tries these, in order:

=over 4

=item 1. A language tag such as C<en-GB> inside the C<HTTP_USER_AGENT> string.

=item 2. L<HTTP::BrowserDetect>, if it is installed.

=item 3. L</country>.

=item 4. C<GEOIP_COUNTRY_CODE>.

=back

Returns C<undef> when nothing is found.

=head3 API SPECIFICATION

=head4 Input

    {}

=head4 Output

    {
        type     => 'object',
        isa      => 'Locale::Object::Country',
        optional => 1,
    }

=head4 Domains

No arguments. Besides the inputs of L</country>:

    Input            Valid                     Invalid and the result
    ---------------  ------------------------  ----------------------
    HTTP_USER_AGENT  1 to 512 printable ASCII  ignored with a warning
                     characters

=head3 EXAMPLE

    local $ENV{REMOTE_ADDR} = '8.8.8.8';
    my $l = CGI::Lingua->new(supported => ['en']);
    if(my $locale = $l->locale()) {
        print $locale->name(), "\n";              # e.g. "United States"
        print $locale->currency()->code(), "\n";  # e.g. "USD"
    }

=head3 MESSAGES

    "HTTP_USER_AGENT contains invalid characters or exceeds length limit; ignoring"

=head3 PSEUDOCODE

    1. Return the remembered answer if there is one
    2. Parse HTTP_USER_AGENT parenthetical for xx-YY language tag
    3. Try HTTP::BrowserDetect on the full User-Agent string
    4. Fall back to country() IP lookup
    5. Fall back to GEOIP_COUNTRY_CODE env var (ISO 3166-1 validated)
    6. Return undef if all strategies fail

=cut

# Major premise: A found country object is remembered.
# Minor premise: The search may fail.
# Impossible: A failure being remembered.
sub locale {
	my $self = shift;
	local ($@, $!);	# evals below must not leak to the caller

	# One store, so a failed search (undef) is tried again next time
	return $self->{_locale} ||= $self->_find_locale();
}

# -- _find_locale --------------------------------------------------------------
#
# Purpose:      Search for the visitor's Locale::Object::Country, without
#               remembering it (locale() does that).
# Entry:        $self -- a CGI::Lingua object.
# Exit:         A Locale::Object::Country object, or undef.
# Premises:     country() returns undef, "Unknown" or two lower-case letters,
#               so its answer never needs CR or LF stripped.
# Side effects: May call country(), which caches the country.
sub _find_locale {
	my $self = shift;
	my $env = $self->_env();

	# Validate and untaint HTTP_USER_AGENT before passing to any parser.
	# The User-Agent header is attacker-controlled; apply the same discipline
	# as HTTP_ACCEPT_LANGUAGE.  Printable ASCII (0x20-0x7e), bounded length.
	my $agent;
	if(defined(my $raw_agent = $env->{'HTTP_USER_AGENT'})) {
		if($raw_agent =~ /^([\x20-\x7e]{1,$UA_MAX})\z/a) {
			$agent = $1;    # untainted
		} else {
			$self->_warn({ warning => 'HTTP_USER_AGENT contains invalid characters or exceeds length limit; ignoring' });
		}
	}

	# First try: parse the language tag from the User-Agent parenthetical
	if(defined($agent) && ($agent =~ /\((.+)\)/)) {
		foreach my $candidate (split(/;/, $1)) {
			# One anchored match, spaces and all: nothing to trim first
			if($candidate =~ /\A\s*+[a-zA-Z]{2}-([a-zA-Z]{2})\s*+\z/) {
				local $SIG{__WARN__} = undef;
				if(my $c = $self->_code2country($1)) {
					return $c;
				}
			}
		}

		# Second try: HTTP::BrowserDetect (works for more User-Agents)
		if(eval { require HTTP::BrowserDetect }) {
			my $browser = HTTP::BrowserDetect->new($agent);
			# Validate country() result before use -- the return value comes from
			# the third-party module and is not yet untainted or range-checked.
			if($browser) {
				my $bc = $browser->country() // '';
				if($bc =~ /\A([A-Za-z]{2})\z/a) {
					if(my $c = $self->_code2country($1)) {
						return $c;
					}
				}
			}
		}
	}

	# Third try: IP address
	# country() has checked its answer against $COUNTRY_RE, so there is no
	# CR or LF to strip
	if(my $country = $self->country()) {
		my $c;
		eval {
			local $SIG{__WARN__} = sub { die $_[0] };
			$c = $self->_code2country($country);
		};
		return $c if(!$@ && $c);
	}

	# Fourth try: mod_geoip env var -- apply the same ISO 3166-1 validation
	# used in country() to guard against spoofed or malformed values
	if(defined($env->{'GEOIP_COUNTRY_CODE'})) {
		if($env->{'GEOIP_COUNTRY_CODE'} =~ $HEADER_COUNTRY_RE) {
			if(my $c = $self->_code2country(lc($1))) {
				return $c;
			}
		}
	}
	return undef;
}

=head2 time_zone

Returns the visitor's time zone, as an IANA time zone name,
for example C<'Europe/London'> or C<'America/New_York'>.

When C<REMOTE_ADDR> is set, it uses a MaxMind GeoIP2 or GeoLite2 City database
(see L</@CGI::Lingua::GEOIP2_MMDB>), then L<Geo::IP>, if a database is installed,
and otherwise asks the web services in the C<timezone_providers> argument of
L</new> (by default country.is; this needs L<LWP::UserAgent::Throttled> and
L<JSON::Parse>, and L<LWP::Protocol::https> for an C<https> service).

B<Request limits.> Requests to a built-in service are spaced to stay within
its limit, so a process that looks up several visitors in quick succession
waits, up to 0.1 seconds for country.is and 1.4 seconds for ip-api.com. If a service says that its limit is
reached (HTTP status 429, or ip-api.com's C<X-Rl: 0>), it is not asked again
until the time it gives, and never for more than an hour. Give a C<cache> to
L</new> so that this, and each answer (for an hour), is shared between
processes; this matters for CGI scripts, where every request is a new process.

When C<REMOTE_ADDR> is not set (for example on the command line),
it returns the time zone of the computer that runs the program.

Returns C<undef> when the time zone cannot be found.

=head3 API SPECIFICATION

=head4 Input

    {}

=head4 Output

    {
        type     => 'string',
        matches  => qr/^[A-Za-z][A-Za-z0-9_+\-\/]*$/,
        optional => 1,
    }

=head4 Domains

No arguments. Besides REMOTE_ADDR (as for L</country>, except that private
addresses are looked up too):

    Input                  Valid                          Invalid and the result
    ---------------------  -----------------------------  ------------------------
    zone, from any source  1 to 51 characters: a letter,  undef with a warning
                           then A-Z a-z 0-9 _ + - /
    the zone file          its first word, within its     the next source is tried
                           first 256 bytes

=head3 EXAMPLE

    local $ENV{REMOTE_ADDR} = '8.8.8.8';
    my $l = CGI::Lingua->new(supported => ['en']);
    print $l->time_zone() // 'unknown';   # e.g. "America/New_York"

=head3 MESSAGES

These are warnings. C<time_zone()> does not die.

    "Couldn't determine the timezone"
    "X.X.X.X isn't a valid IP address"
    "LWP::UserAgent::Throttled is absent; cannot ask for the time zone over the web"
    "JSON::Parse is absent; cannot read ... answers" (naming the service)
    "... returned unparseable JSON: ..."
    "... rate limit reached; not asking it for N seconds"
    "DateTime::TimeZone::Local failed: ..."
    "Discarding malformed timezone '...'"
    "... lookup failed: ..."
    "Cache get failed: ...", "Cache set failed: ..."
    "Discarding malformed cache entry for ..."
    "Can't open ... with IP::Geolocation::MMDB or MaxMind::DB::Reader; not using it"

=head3 PSEUDOCODE

    1. Return the remembered answer if there is one
    2. If REMOTE_ADDR is set:
       a. Untaint and validate the IP
       b. Try location/time_zone in a GeoIP2 / GeoLite2 City .mmdb (local DB)
       c. Try Geo::IP->time_zone() (local DB)
       d. Return the zone saved in the cache for this address, if any
       e. Ask each of timezone_providers in turn with
          LWP::UserAgent::Throttled, skipping one that is backing off
    3. If REMOTE_ADDR is absent (local/CLI mode):
       a. Read /etc/timezone if readable
       b. Fall back to DateTime::TimeZone::Local->TimeZone()->name()
    4. Discard the answer if it does not look like an IANA name
    5. Warn "Couldn't determine the timezone" and return undef if all fail

=cut

# Major premise: The answer is undef or matches $ZONE_RE.
# Minor premise: With REMOTE_ADDR ask about it; without, ask this machine.
# Impossible: A look-up of an invalid address; a die.
sub time_zone {
	my $self = shift;
	local ($@, $!);	# evals, open() and HTTP calls must not leak to the caller

	$self->_trace('Entered time_zone');

	if($self->{_timezone}) {
		$self->_trace('quick return: ', $self->{_timezone});
		return $self->{_timezone};
	}

	my $raw_ip = $self->_env()->{'REMOTE_ADDR'};

	if(defined $raw_ip) {
		# Untaint before any external use -- kept in sync with country()'s pattern,
		# including the mixed-notation branch for ::ffff:a.b.c.d addresses.
		my $ip = _untaint_ip($raw_ip);
		unless(defined($ip) && _is_address($ip)) {
			$self->_warn({ warning => _printable($raw_ip) . " isn't a valid IP address" });
			return undef;
		}

		# A GeoIP2 / GeoLite2 City database has the zone; a Country one does
		# not.  The value is checked against $ZONE_RE below.
		if(my $record = $self->_mmdb_record($ip)) {
			if(ref($record->{location}) eq 'HASH') {
				$self->{_timezone} = $record->{location}{time_zone};
			}
		}

		unless($self->{_timezone}) {
			if($self->{_have_geoip} == $GEO_UNKNOWN) {
				$self->_load_geoip();
			}
			if($self->{_have_geoip} == $GEO_PRESENT) {
				eval { $self->{_timezone} = $self->{_geoip}->time_zone($ip) };
			}
		}

		unless($self->{_timezone}) {
			$self->_resolve_time_zone_via_web($ip);
		}
	} else {
		# Local connection -- read from /etc/timezone or DateTime::TimeZone
		if(defined(my $tz = $self->_read_zone_file())) {
			$self->{_timezone} = $tz;
		} else {
			# DateTime::TimeZone::Local::TimeZone() is not available on all
			# platforms/versions (absent on some Windows Perl builds); guard
			# so time_zone() degrades to undef rather than dying.
			eval {
				local $SIG{__DIE__};
				require DateTime::TimeZone::Local;
				$self->{_timezone} = DateTime::TimeZone::Local->TimeZone()->name();
			};
			$self->_warn({ warning => "DateTime::TimeZone::Local failed: $@" }) if $@;
		}
	}

	# Validate the timezone string against a permissive but bounded IANA pattern.
	# Rejects XSS payloads (e.g. "Europe/London<script>...") from hostile JSON
	# responses while accepting all real IANA zone names (e.g. "America/New_York",
	# "Etc/GMT+8", "UTC").
	if(defined($self->{_timezone}) &&
	   (ref($self->{_timezone}) || ($self->{_timezone} !~ $ZONE_RE))) {
		$self->_warn({ warning => "Discarding malformed timezone '" . _printable($self->{_timezone}) . "'" });
		delete $self->{_timezone};
	}

	unless(defined($self->{_timezone})) {
		$self->_warn({ warning => "Couldn't determine the timezone" });
	}
	return $self->{_timezone};
}

# -- _resolve_time_zone_via_web --------------------------------------------
# Purpose:      Ask each of the timezone_providers until one names a zone.
# Entry:        $ip -- validated, untainted IP string.
# Exit:         Sets $self->{_timezone} if a provider gave a zone.
# Premises:     Modules load or not whichever provider is asked, so both are
#               tried once, before the loop.
# Side Effects: Network I/O, which may first sleep to keep within a service's
#               request limit; reads and writes the cache.
sub _resolve_time_zone_via_web
{
	my ($self, $ip) = @_;

	my @providers = @{$self->{_timezone_providers}};
	return unless(@providers);

	my $cache = $self->{_cache};
	if($cache && (my $zone = $self->_cache_get_valid($CACHE_NS . "timezone:$ip", $ZONE_RE))) {
		$self->{_timezone} = $zone;
		return;
	}

	unless(eval { local $SIG{__DIE__}; require LWP::UserAgent::Throttled; 1 }) {
		$self->_warn({ warning => 'LWP::UserAgent::Throttled is absent; cannot ask for the time zone over the web' });
		return;
	}
	# Whether JSON::Parse loads does not depend on the provider, so ask once
	unless(eval { local $SIG{__DIE__}; require JSON::Parse; 1 }) {
		$self->_warn({ warning => "JSON::Parse is absent; cannot read $providers[0]{name} answers" });
		return;
	}

	for my $provider (@providers) {
		my ($name, $url, $field, $throttle) = @{$provider}{qw(name url field throttle)};
		my $key = $self->{'ip_api_key'};
		if(($name eq 'ip-api.com') && $key) {
			($url, $throttle) = ($IP_API_PRO_URL . $key, undef);
		}
		$url =~ s/\{ip\}/$ip/g;
		my ($host) = $url =~ m{^https?://([^/]+)};

		if(my $wait = $self->_backoff_remaining($host)) {
			$self->_debug("Not asking $name for another $wait seconds");
			next;
		}

		$self->_debug("Look up $ip on $name");
		my $response = eval {
			local $SIG{__DIE__};
			# env_proxy: as LWP::Simple, honour http_proxy and friends
			$_throttled_ua ||= LWP::UserAgent::Throttled->new(agent => __PACKAGE__ . "/$VERSION", env_proxy => 1);
			$_throttled_ua->throttle({ lc($host) => $throttle }) if($throttle);
			# Shared by every object, so set for each request
			$_throttled_ua->timeout(_check_timeout($self->{'timeout'}, $self->{'logger'}));
			$_throttled_ua->get($url);
		};
		unless($response) {
			my $error = $@ || 'no response';
			$error =~ s/\Q$key\E/***/g if($key);
			$self->_warn({ warning => "$name lookup failed: $error" });
			next;
		}

		# ip-api.com counts down in X-Rl and gives the seconds left in X-Ttl;
		# others send 429, perhaps with Retry-After
		my $remaining = $response->header('X-Rl');
		my $too_many = ($response->code() == $HTTP_TOO_MANY);
		if($too_many || (defined($remaining) && ($remaining eq '0'))) {
			$self->_back_off($name, $host, $response->header('X-Ttl') // $response->header('Retry-After'));
			next if($too_many);
		}
		unless($response->is_success()) {
			$self->_warn({ warning => "$name lookup failed: " . _printable($response->status_line()) })
				unless($response->code() == $HTTP_NOT_FOUND);
			next;
		}

		my $zone;
		eval {
			local $SIG{__DIE__};
			$zone = JSON::Parse::parse_json($response->decoded_content());
			$zone = $zone->{$_} for split(/\./, $field);
		};
		$self->_warn({ warning => "$name returned unparseable JSON: $@" }) if $@;
		next unless($zone);

		# Check now, so that junk does not stop the next provider
		if(ref($zone) || ($zone !~ $ZONE_RE)) {
			$self->_warn({ warning => "Discarding malformed timezone '" . _printable($zone) . "'" });
			next;
		}
		$self->{_timezone} = $zone;
		$self->_cache_call($cache, 'set', $CACHE_NS . "timezone:$ip", $zone, $CACHE_TTL_SHORT) if($cache);
		return;
	}
	return;
}

# -- _backoff_remaining ----------------------------------------------------
# Purpose:      How long, in seconds, a service is still to be left alone.
# Entry:        $host -- the service's host.
# Exit:         0 if it may be asked now.
# Notes:        CGI runs each request in a new process, so the time is also
#               kept in the cache.
# Major premise: No stored time can silence a service for long.
# Minor premise: The process and the cache may each hold one.
# Impossible: A wait below 0 or above $BACKOFF_MAX.
sub _backoff_remaining
{
	my ($self, $host) = @_;

	my $until = $BACKOFF_UNTIL{$host} || 0;
	if($self->{_cache} && (my $cached = $self->_cache_get_valid($CACHE_NS . "backoff:$host", $SECONDS_RE))) {
		$until = $cached if($cached > $until);
	}
	my $wait = $until - time();
	return (($wait > 0) && ($wait <= $BACKOFF_MAX)) ? $wait : 0;
}

# -- _back_off -------------------------------------------------------------
# Purpose:      Leave a service alone because its request limit is reached.
# Entry:        $name, $host -- the service
#               $seconds -- what its headers said, if anything
# Side Effects: Sets %BACKOFF_UNTIL and a cache entry; warns.
# Major premise: A back-off lasts 1 to $BACKOFF_MAX seconds.
# Minor premise: The header may be missing, junk or huge.
# Impossible: A back-off outside those limits.
sub _back_off
{
	my ($self, $name, $host, $seconds) = @_;

	$seconds = (defined($seconds) && ($seconds =~ $SECONDS_RE)) ? $1 : $BACKOFF_DEFAULT;
	$seconds = $BACKOFF_MAX if($seconds > $BACKOFF_MAX);
	$seconds ||= 1;

	$BACKOFF_UNTIL{$host} = time() + $seconds;
	$self->_cache_call($self->{_cache}, 'set', $CACHE_NS . "backoff:$host", $BACKOFF_UNTIL{$host}, $seconds) if($self->{_cache});
	$self->_warn({ warning => "$name rate limit reached; not asking it for $seconds seconds" });
	return;
}

# -- _read_zone_file ------------------------------------------------------
# Purpose:      Read the system time zone name from $ZONE_FILE (normally
#               /etc/timezone) for command-line use.
# Entry:        none.
# Exit:         The zone name, or undef if the file is missing, unreadable,
#               not a regular file, empty, or does not hold a zone name.
# Notes:        Only a regular file is opened, and at most $ZONE_FILE_MAX bytes
#               are read: a symlink to /dev/zero or /dev/urandom, or a huge
#               file, must not hang the request or exhaust memory.  CORE::
#               calls bypass autodie, so a failure returns undef, not a die.
# Major premise: Reading a file cannot hang or exhaust memory.
# Minor premise: The path may be anything.
# Impossible: Opening a non-regular file; returning a non-zone.
sub _read_zone_file
{
	my $self = shift;

	return undef unless -f $ZONE_FILE && -r _;
	CORE::open(my $fin, '<', $ZONE_FILE) or return undef;
	my $got = CORE::read($fin, my $buf, $ZONE_FILE_MAX);
	CORE::close($fin);
	return undef unless $got;

	# First word of the file; surrounding spaces and newlines are not part of it
	my ($zone) = $buf =~ /\A\s*(\S+)/;
	unless(defined($zone) && ($zone =~ $ZONE_RE)) {
		$self->_debug("$ZONE_FILE does not hold a time zone name");
		return undef;
	}
	return $zone;
}

=head2 script($tag)

Returns the script a language is written in, as an ISO 15924 code such as
C<'Latn'>, C<'Cyrl'>, C<'Arab'>, C<'Hans'> or C<'Hant'>.

With a language tag, it answers for that tag:

=over 4

=item 1. the script the tag names (C<sr-Latn> is C<Latn>);

=item 2. else the usual script of the language in that region
(C<zh-TW> is C<Hant>, C<pa-PK> is C<Arab>);

=item 3. else the usual script of the language (C<zh> is C<Hans>, C<sr> is
C<Cyrl>). A language not known to use another script is taken to use
C<Latn>.

=back

Without a tag (or with C<undef>), it answers for the language negotiated by
L</language>, using what the visitor said about it: the script or region of
their highest-priority tag in that language, or a locale such as
C<sr_RS@latin> on the command line. If they said nothing about that language,
the region comes from their country when it is already known.

Returns C<undef> when there is no language, or C<$tag> is not a language tag.

A tag with a script, such as C<zh-Hant>, in your C<supported> list is not
matched by L</language>; use L</lookup($default)> for those, and give its
answer to this method.

=head3 API SPECIFICATION

=head4 Input

    {
        tag => { type => 'string', optional => 1, position => 0 },
    }

=head4 Output

    {
        type     => 'string',
        matches  => qr/^[A-Z][a-z]{3}$/,
        optional => 1,
    }

=head4 Domains

    Input  Valid                      Invalid and the result
    -----  -------------------------  ----------------------
    tag    a language of 2 or 3       anything else: undef
           letters, then subtags of
           1 to 8, joined by - or _;
           undef for the negotiated
           language

=head3 EXAMPLE

    $l->script('zh-TW');	# Hant
    $l->script('sr');	# Cyrl
    $l->script('sr-Latn-RS');	# Latn

    # Accept-Language: sr-Latn
    my $l = CGI::Lingua->new(supported => ['sr']);
    print $l->script(), "\n";	# Latn

=cut

# Major premise: What the visitor asked for outranks what was matched.
# Minor premise: A given tag, a locale modifier, a requested tag or the
#	region.
# Impossible: A negotiation when a tag is given.
sub script
{
	my ($self, $tag) = @_;
	local ($@, $!);

	return _tag_script($tag) if(defined($tag));

	my $code = $self->language_code_alpha2();
	return undef unless($code);

	# What the visitor asked for says more than what was matched
	my ($preferred) = grep { /^\Q$code\E(?:-|\z)/i } @{$self->lookup_chain()};

	if($self->{_what_language_from_locale}) {
		if(my $script = $self->_locale_script($code)) {
			return $script;
		}
	}
	return _tag_script($preferred) if(defined($preferred));

	my $region = $self->sublanguage_code_alpha2() // $self->{_country} // '';
	return _tag_script(($region =~ /^[A-Za-z]{2}\z/) ? "$code-$region" : $code);
}

=head2 is_rtl($tag)

Returns C<1> if a language is written from right to left, and C<0> if it is
not. It goes by the script (see L</script($tag)>), not by the language alone:
C<az> is left to right, but C<az-IR> and C<az-Arab> are right to left; Kurdish
(C<ku>) is right to left, but C<ku-TR> and C<ku-Latn> are not.

C<$tag> is a language tag, such as the answer from L</lookup($default)>.
Without one, the negotiated language is used; when there is none, the answer
is C<0>.

The right-to-left scripts are Adlam, Arabic, Hanifi Rohingya, Hebrew,
Mandaic, N'Ko, Samaritan, Syriac, Thaana and Yezidi.

=head3 API SPECIFICATION

=head4 Input

    {
        tag => { type => 'string', optional => 1, position => 0 },
    }

=head4 Output

    {
        type     => 'boolean',
        memberof => [0, 1],
    }

=head4 Domains

C<tag> is as for L</script($tag)>. Anything that is not a language tag gives
C<0>.

=head3 EXAMPLE

    local $ENV{HTTP_ACCEPT_LANGUAGE} = 'ar';
    my $l = CGI::Lingua->new(supported => ['ar', 'en']);
    print $l->is_rtl();   # 1
    print $l->is_rtl('pa-PK');   # 1

=cut

# Major premise: Direction belongs to the script.
# Minor premise: The script is known or not.
# Impossible: Anything but 1 or 0.
sub is_rtl
{
	my ($self, $tag) = @_;

	return $RTL_SCRIPTS{$self->script($tag) // ''} ? 1 : 0;
}

=head2 text_direction($tag)

Returns C<'rtl'> (right to left) or C<'ltr'> (left to right), as
L</is_rtl($tag)> decides it. You can use the value directly in the HTML C<dir>
attribute.

When there is no language, it returns C<'ltr'>.

=head3 API SPECIFICATION

=head4 Input

    {
        tag => { type => 'string', optional => 1, position => 0 },
    }

=head4 Output

    {
        type     => 'string',
        memberof => ['ltr', 'rtl'],
    }

=head4 Domains

C<tag> is as for L</script($tag)>. Anything that is not a language tag gives
C<'ltr'>.

=head3 EXAMPLE

    local $ENV{HTTP_ACCEPT_LANGUAGE} = 'he';
    my $l = CGI::Lingua->new(supported => ['he', 'en']);
    print '<html dir="', $l->text_direction(), '">';   # <html dir="rtl">

=cut

# Major premise: It is is_rtl() in words.
# Minor premise: is_rtl() gives 1 or 0.
# Impossible: Disagreement with is_rtl().
sub text_direction
{
	my ($self, $tag) = @_;
	return $self->is_rtl($tag) ? 'rtl' : 'ltr';
}

# -- _tag_script -----------------------------------------------------------
# Purpose:      The script of a language tag: named, else implied by the
#               language and region.
# Entry:        $tag -- anything; need not have been checked.
# Exit:         "Latn" and so on, or undef if $tag is not a language tag.
# Major premise: A named script outranks an implied one.
# Minor premise: Any value.
# Impossible: A script for something that is not a language tag.
sub _tag_script
{
	my $tag = shift;

	return undef if(ref($tag) || ($tag !~ $RANGE_RE));
	my ($language, @subtags) = split(/[-_]/, lc($tag));
	return undef unless($language =~ /^[a-z]{2,3}\z/);

	my $region;
	for my $subtag (@subtags) {
		last if(length($subtag) == 1);	# extensions and private use follow
		return ucfirst($subtag) if($subtag =~ /^[a-z]{4}\z/);
		$region //= uc($subtag) if($subtag =~ /^[a-z]{2}\z/);
	}
	return ($region && $REGION_SCRIPTS{"$language-$region"}) || $LANGUAGE_SCRIPTS{$language} || 'Latn';
}

# -- _locale_script --------------------------------------------------------
# Purpose:      The script named by the locale the language came from
#               ("sr_RS@latin"), which _locale_tag does not keep.
# Entry:        $code -- the negotiated language.
# Exit:         "Latn" and so on, or undef.
# Major premise: Only the locale that gave the language may name the script.
# Minor premise: The first set variable.
# Impossible: The modifier of a different language or variable.
sub _locale_script
{
	my ($self, $code) = @_;

	my $env = $self->_env();
	# The same variable _what_language() used: the first that is set
	my ($locale) = grep { defined($_) && length($_) } map { $env->{$_} } @LOCALE_VARS;

	return undef unless(defined($locale) && ($locale =~ /^\Q$code\E(?![A-Za-z])[A-Za-z0-9_.\-]*\@([a-z]+)\z/i));
	return $LOCALE_MODIFIER_SCRIPTS{lc($1)};
}

=head2 plural_category($n)

Many languages use a different word form for different numbers.
English has two forms ("1 file", "2 files"); Russian has more;
Japanese has only one.

C<plural_category($n)> tells you which form to use for the number C<$n>
in the chosen language.
It returns one of C<'zero'>, C<'one'>, C<'two'>, C<'few'>, C<'many'> or
C<'other'>. These are the Unicode CLDR plural category names.

The rules for about 70 languages are built in, including Arabic (6 forms),
Slavic languages (3 or 4 forms), Celtic languages (up to 6 forms), Hebrew,
Maltese, Romanian, Latvian, Lithuanian and Slovenian.
Other languages use the English rule: C<'one'> for 1, otherwise C<'other'>.

Portuguese counts 0 and 1 as C<'one'>, as in Brazil.
When the chosen variant is European Portuguese (C<pt-PT>), only 1 is.

When no language was found, it always returns C<'other'>.

C<$n> should be a whole number that is zero or more.
A number with a fractional part is cut down to a whole number first
(2.7 becomes 2).
For full CLDR rules, including fractions, use L<Locale::CLDR>.

=head3 API SPECIFICATION

=head4 Input

    [
        { type => 'number', min => 0 },
    ]

=head4 Output

    {
        type     => 'string',
        memberof => ['zero', 'one', 'two', 'few', 'many', 'other'],
    }

=head4 Domains

    Input  Valid                         Invalid and the result
    -----  ----------------------------  ------------------------------
    $n     0 or more; a fraction is cut  undef: croak
           to a whole number             negative or not a number:
                                         outside the contract; Perl may
                                         warn, and the answer means
                                         nothing

=head3 EXAMPLE

    local $ENV{HTTP_ACCEPT_LANGUAGE} = 'ru';
    my $l = CGI::Lingua->new(supported => ['ru']);
    print $l->plural_category(1);    # "one"
    print $l->plural_category(3);    # "few"
    print $l->plural_category(11);   # "many"

=head3 MESSAGES

    "plural_category: $n must be defined"
        - dies (croak) when $n is undef

=cut

# CLDR plural category rules (https://unicode.org/cldr/charts/42/supplemental/language_plural_rules.html).
# Values are coderefs: ($n) -> category string.  Languages absent from this
# table fall back to the standard one/other rule inside plural_category().
my %PLURAL_RULES = (

	# -- No plural distinction (always 'other') ----------------------------
	(map { $_ => sub { 'other' } }
		qw(az bm bo dz id ig ii in ja jbo jv jw kde kea km ko lkt lo ms
		   my nqo root sah ses sg th to vi wo yo zh)),

	# -- Standard: n == 1 -> 'one', else 'other' ---------------------------
	# pt_PT is not a language code: plural_category() picks it for pt-PT
	(map { $_ => sub { int($_[0]) == 1 ? 'one' : 'other' } }
		qw(af an ast bg bn brx ca cgg da de el en eo es et eu fi
		   gl gsw gu ha haw hu ia it kcg kk kl lb lg mas ml mn mr
		   nb nd ne nl nn nyn om or pa pap rm rof rwk saq seh sn so
		   sq ss ssy st sv sw ta te teo tig tk tl tn ts ur wae xh xog pt_PT)),

	# -- French / Portuguese (except pt-PT): n <= 1 -> 'one' ----------------
	(map { $_ => sub { int($_[0]) <= 1 ? 'one' : 'other' } } qw(fr pt)),

	# -- Arabic: zero/one/two/few/many/other -------------------------------
	ar => sub {
		my $n    = int($_[0]);
		my $m100 = $n % 100;
		return 'zero'  if $n == 0;
		return 'one'   if $n == 1;
		return 'two'   if $n == 2;
		return 'few'   if $m100 >= 3  && $m100 <= 10;
		return 'many'  if $m100 >= 11 && $m100 <= 99;
		return 'other';
	},

	# -- Hebrew: one/two/many/other ----------------------------------------
	he => sub {
		my $n = int($_[0]);
		return 'one'  if $n == 1;
		return 'two'  if $n == 2;
		return 'many' if $n != 0 && $n % 10 == 0;
		return 'other';
	},

	# -- Russian / Ukrainian / Belarusian: one/few/many --------------------
	(map { $_ => sub {
		my $n    = int($_[0]);
		my $m10  = $n % 10;
		my $m100 = $n % 100;
		return 'one' if $m10 == 1 && $m100 != 11;
		return 'few' if $m10 >= 2 && $m10 <= 4 && ($m100 < 10 || $m100 >= 20);
		return 'many';
	} } qw(ru uk be)),

	# -- Polish: one/few/many ----------------------------------------------
	pl => sub {
		my $n    = int($_[0]);
		my $m10  = $n % 10;
		my $m100 = $n % 100;
		return 'one' if $n == 1;
		return 'few' if $m10 >= 2 && $m10 <= 4 && ($m100 < 10 || $m100 >= 20);
		return 'many';
	},

	# -- Czech / Slovak: one/few/other ------------------------------------
	(map { $_ => sub {
		my $n = int($_[0]);
		return 'one' if $n == 1;
		return 'few' if $n >= 2 && $n <= 4;
		return 'other';
	} } qw(cs sk)),

	# -- Romanian: one/few/other -------------------------------------------
	ro => sub {
		my $n    = int($_[0]);
		my $m100 = $n % 100;
		return 'one' if $n == 1;
		return 'few' if $n == 0 || ($m100 >= 1 && $m100 <= 19);
		return 'other';
	},

	# -- Latvian: zero/one/other -------------------------------------------
	lv => sub {
		my $n    = int($_[0]);
		my $m10  = $n % 10;
		my $m100 = $n % 100;
		return 'zero'  if $m10 == 0 || ($m100 >= 11 && $m100 <= 19);
		return 'one'   if $m10 == 1 && $m100 != 11;
		return 'other';
	},

	# -- Lithuanian: one/few/other -----------------------------------------
	lt => sub {
		my $n    = int($_[0]);
		my $m10  = $n % 10;
		my $m100 = $n % 100;
		return 'one' if $m10 == 1 && ($m100 < 10 || $m100 >= 20);
		return 'few' if $m10 >= 2 && ($m100 < 10 || $m100 >= 20);
		return 'other';
	},

	# -- Slovenian: one/two/few/other --------------------------------------
	sl => sub {
		my $m100 = int($_[0]) % 100;
		return 'one'   if $m100 == 1;
		return 'two'   if $m100 == 2;
		return 'few'   if $m100 == 3 || $m100 == 4;
		return 'other';
	},

	# -- Welsh: zero/one/two/few/many/other -------------------------------
	cy => sub {
		my $n = int($_[0]);
		return 'zero'  if $n == 0;
		return 'one'   if $n == 1;
		return 'two'   if $n == 2;
		return 'few'   if $n == 3;
		return 'many'  if $n == 6;
		return 'other';
	},

	# -- Irish: one/two/few/many/other ------------------------------------
	ga => sub {
		my $n = int($_[0]);
		return 'one'  if $n == 1;
		return 'two'  if $n == 2;
		return 'few'  if $n >= 3 && $n <= 6;
		return 'many' if $n >= 7 && $n <= 10;
		return 'other';
	},

	# -- Maltese: one/two/few/many/other ----------------------------------
	mt => sub {
		my $n    = int($_[0]);
		my $m100 = $n % 100;
		return 'one'  if $n == 1;
		return 'two'  if $n == 2;
		return 'few'  if $n == 0 || ($m100 >= 3  && $m100 <= 10);
		return 'many' if $m100 >= 11 && $m100 <= 19;
		return 'other';
	},
);

# Major premise: The answer is a CLDR category.
# Minor premise: $n is defined; a language may be unknown or have no rule.
# Impossible: undef or any other word.
sub plural_category
{
	my ($self, $n) = @_;
	Carp::croak('plural_category: $n must be defined') unless defined $n;
	my $code = $self->language_code_alpha2() // return 'other';
	# European Portuguese is the one region with its own rule
	$code = 'pt_PT' if $code eq 'pt' && lc($self->sublanguage_code() // '') eq 'pt';
	my $rule = $PLURAL_RULES{$code} // sub { int($_[0]) == 1 ? 'one' : 'other' };
	return $rule->($n);
}

=head2 translation_file($dir, $ext)

Finds the translation file for the chosen language in the directory C<$dir>,
and returns its path.

It tries these file names, in order, and returns the first one that is a
readable regular file:

=over 4

=item 1. C<$dir/$lang-$sublang.$ext>  (for example F<en-gb.json>)

=item 2. C<$dir/$lang.$ext>           (for example F<en.json>)

=back

C<$ext> is the file extension. It is C<'json'> if you do not give it.
You can write it with or without the dot (C<'po'> or C<'.po'>).

Returns C<undef> when no such file exists, when no language was found,
when C<$dir> is C<undef>, or when C<$dir> or C<$ext> is unsafe (see below).
A directory, a device (such as F</dev/urandom>), a broken symbolic link or a
file you cannot read is never returned, even if it has the right name.

For safety, C<$dir> must be a non-empty string (not a reference) without
C<..> or a null byte, and C<$ext> may only contain letters, digits and C<->.
Control characters in a rejected value are shown as C<\xNN> in the warning.

=head3 API SPECIFICATION

=head4 Input

    [
        { type => 'string', min => 1 },
        { type => 'string', min => 1, matches => qr/^\.?[A-Za-z0-9-]+$/, optional => 1 },
    ]

=head4 Output

    {
        type     => 'string',
        optional => 1,
    }

=head4 Domains

    Input  Valid                        Invalid and the result
    -----  ---------------------------  ----------------------------
    $dir   non-empty string without     undef: undef
           ".." or NUL; any encoding    others: undef with a warning
           the file system takes
    $ext   one or more of A-Z a-z 0-9   undef with a warning
           -, with or without one
           leading dot; undef for json

=head3 EXAMPLE

    local $ENV{HTTP_ACCEPT_LANGUAGE} = 'en-gb';
    my $l = CGI::Lingua->new(supported => ['en-gb', 'en']);

    my $path = $l->translation_file('/var/www/i18n');
    # '/var/www/i18n/en-gb.json' if it exists,
    # else '/var/www/i18n/en.json' if it exists,
    # else undef

    # A different extension
    my $po = $l->translation_file('/var/www/i18n', 'po');

=head3 MESSAGES

These are warnings. C<translation_file()> does not die.

    "translation_file: unsafe directory '...' rejected"
    "translation_file: unsafe extension '...' rejected"

=cut

# Major premise: The path stays in $dir and names a readable file.
# Minor premise: $dir and $ext come from the caller.
# Impossible: Traversal, a directory or a device being returned.
sub translation_file
{
	my ($self, $dir, $ext) = @_;
	local $!;	# a failed file test sets $!
	return undef unless defined $dir;

	# Reject traversal attempts in the directory argument.  A real translation
	# directory never needs '..' or null bytes; an empty name would mean "/",
	# and a reference would be used as the string "ARRAY(0x...)".
	if(ref($dir) || !length($dir) || $dir =~ /\.\./ || $dir =~ /\x00/) {
		$self->_warn({ warning => "translation_file: unsafe directory '" . _printable($dir) . "' rejected" });
		return undef;
	}

	$ext //= 'json';
	$ext =~ s/^\.//;    # accept '.json' or 'json'

	# Valid extensions are letters, digits and hyphens only (e.g. 'json', 'po',
	# 'yml'); \z, not $, so "json\n" is refused too
	unless($ext =~ /^[A-Za-z0-9\-]+\z/) {
		$self->_warn({ warning => "translation_file: unsafe extension '" . _printable($ext) . "' rejected" });
		return undef;
	}

	# The codes become part of a path, so check their shape even though they
	# come from the negotiated language
	my $lang = $self->language_code_alpha2();
	return undef unless defined($lang) && ($lang =~ $LANG_CODE_RE);
	my @candidates;
	if(defined(my $sub = $self->sublanguage_code())) {
		push @candidates, "$lang-$sub" if $sub =~ $REGION_CODE_RE;
	}
	push @candidates, $lang;

	# A translation file must be a readable regular file: a directory, a
	# device such as /dev/urandom, a dangling symlink or an unreadable file
	# named en.json is not one, and handing it back would only fail later
	for my $code (@candidates) {
		my $path = "$dir/$code.$ext";
		return $path if -f $path && -r _;
	}
	return undef;
}

# -- _printable ------------------------------------------------------------
# Purpose:      Make a caller-supplied value safe to put in a log message:
#               control and non-ASCII characters (newlines that would forge
#               log lines, NULs, terminal escapes) become \xNN.
# Entry:        $value -- any scalar; a reference is shown as its type.
# Exit:         A printable ASCII string.
# Major premise: A log line cannot be forged.
# Minor premise: Any scalar.
# Impossible: A control or non-ASCII character in the answer.
sub _printable
{
	my $value = shift;
	return 'undef' unless defined($value);
	return ref($value) . ' reference' if ref($value);
	$value =~ s/([^\x20-\x7e])/sprintf('\\x%02x', ord($1))/ge;
	return $value;
}

# -- _code2language --------------------------------------------------------
# Purpose:      Translate a 2-char language code to its English name, with
#               optional CHI caching.
# Entry:        $code -- 2-char ISO 639-1 code; must be defined and non-empty.
# Exit:         Human-readable language name string, or undef.
# Side Effects: Reads/writes cache.
# Major premise: The cache does not change the answer.
# Minor premise: With or without a cache; hit or miss.
# Impossible: A name for an empty code; a poisoned name.
sub _code2language
{
	my ($self, $code) = @_;

	return unless $code;
	if(defined($self->{_country})) {
		$self->_debug("_code2language $code, country ", $self->{_country});
	} else {
		$self->_debug("_code2language $code");
	}

	unless($self->{_cache}) {
		return Locale::Language::code2language($code);
	}

	if(my $from_cache = $self->_cache_get_valid($CACHE_NS . "code2language:$code", $NAME_RE)) {
		$self->_trace("_code2language found in cache $from_cache");
		return $from_cache;
	}

	# Compute, cache, then return the value separately --
	# CHI->set() is not guaranteed to return the stored value across all drivers
	$self->_trace('_code2language not in cache, storing');
	my $name = Locale::Language::code2language($code);
	if(defined $name) {
		$self->_cache_call($self->{_cache}, 'set', $CACHE_NS . "code2language:$code", $name, $CACHE_TTL_LONG);
	}
	return $name;
}

# -- _region_name ----------------------------------------------------------
# Purpose:      The English name of the region of a language tag.
# Entry:        $code -- "gb", "419" or "arg" (any case).
# Exit:         The name, or undef if the code is not known.
# Major premise: A region is two letters, three digits or three letters.
# Minor premise: Each kind has its own table.
# Impossible: A name for an unknown code.
sub _region_name
{
	my ($self, $code) = @_;

	return unless(defined($code));
	return $M49_REGIONS{$code} if($code =~ /^[0-9]{3}\z/a);
	return $self->_code2countryname($code) if(length($code) != 3);

	# The warning filter: see _country_short_name
	{ local $SIG{__WARN__} = _warn_filter(qr/redefined/); require Locale::Codes::Country }
	my $alpha2 = Locale::Codes::Country::country_code2code(lc($code), 'alpha-3', 'alpha-2');
	return $alpha2 ? $self->_code2countryname(lc($alpha2)) : undef;
}

# -- _code2country ---------------------------------------------------------
# Purpose:      Translate a 2-char country code to a Locale::Object::Country
#               object, suppressing the expected "No result found" warning.
# Entry:        $code -- 2-char ISO 3166-1 alpha-2 code (any case).
# Exit:         Locale::Object::Country object, or undef.
# Side Effects: None beyond the Locale::Object::Country look-up.
# Major premise: A missing database is found out once per process.
# Minor premise: The sentinel is untried, absent or present.
# Impossible: Another look-up after it is known to be absent.
sub _code2country
{
	my ($self, $code) = @_;

	return unless $code;
	if($self->{_country}) {
		$self->_trace(">_code2country $code, country ", $self->{_country});
	} else {
		$self->_trace(">_code2country $code");
	}

	my $rc;
	if($_locale_object_db_ok // 1) {
		# Suppress the routine "No result found" warning; catch the database-
		# absent exception that Windows installations sometimes throw.
		local $SIG{__WARN__} = _warn_filter(qr/No result found in country table/);
		eval { $rc = Locale::Object::Country->new(code_alpha2 => $code) };
		if($@) {
			$_locale_object_db_ok = 0
				if $@ =~ $NO_DATABASE_RE;
			$rc = undef;
		} else {
			$_locale_object_db_ok = 1;
		}
	}
	$self->_trace('<_code2country ', $code || 'undef');
	return $rc;
}

# -- _country_short_name ---------------------------------------------------
# Purpose:      Return the common short English name for an ISO 3166-1 alpha-2
#               code when Locale::Object's database is unavailable.  Uses
#               %COUNTRY_SHORT_NAMES overrides for codes where Locale::Codes
#               returns the full ISO official name rather than the short form.
# Entry:        $code -- 2-char country code (any case).
# Exit:         Short name string, or undef.
# Major premise: Common names are preferred to official ones.
# Minor premise: The override table, then Locale::Codes.
# Impossible: An official long name for a code in the table.
sub _country_short_name
{
	my ($self, $code) = @_;
	return unless defined($code);
	my $lc = lc($code);
	return $COUNTRY_SHORT_NAMES{$lc} if exists $COUNTRY_SHORT_NAMES{$lc};
	# Locale::Object may have partially initialised Locale::Codes::Country as a
	# dependency before we get here; suppress the spurious 'redefine' warning
	# that some Perl/Locale::Codes combinations produce on first full load.
	{ local $SIG{__WARN__} = _warn_filter(qr/redefined/);
	  require Locale::Codes::Country; }
	return Locale::Codes::Country::code2country($lc, 'alpha-2');
}

# -- _code2countryname -----------------------------------------------------
# Purpose:      Translate a 2-char country code to its English name string,
#               with optional CHI caching.
# Entry:        $code -- 2-char ISO 3166-1 alpha-2 code.
# Exit:         Country name string, or undef.
# Premises:     The cache only saves time, so there is one way to find a name,
#               with a cache read before it and a write after it.
# Side Effects: Reads/writes cache.
sub _code2countryname
{
	my ($self, $code) = @_;

	return unless $code;
	$self->_trace(">_code2countryname $code");

	my $key = $CACHE_NS . "code2countryname:$code";
	if($self->{_cache}) {
		if(my $from_cache = $self->_cache_get_valid($key, $NAME_RE)) {
			$self->_trace("_code2countryname found in cache $from_cache");
			return $from_cache;
		}
	}

	# Without Locale::Object's database (common on Windows) fall back to
	# Locale::Codes::Country with a short-name correction table.
	my $country = $self->_code2country($code);
	my $name = defined($country) ? $country->name() : $self->_country_short_name($code);

	$self->_trace('<_code2countryname ', $name // 'undef');
	if(defined($name) && $self->{_cache}) {
		$self->_cache_call($self->{_cache}, 'set', $key, $name, $CACHE_TTL_LONG);
	}
	return $name;
}

# -- _log ------------------------------------------------------------------
# Purpose:      Append a message to $self->{messages} and forward to the
#               optional logger object.
# Entry:        $level -- log level string (debug/info/notice/warn/trace/error);
#               @messages -- one or more strings to concatenate.
# Exit:         void
# Side Effects: Mutates $self->{messages}; calls logger method if set.
# Major premise: Messages belong to an object.
# Minor premise: A class call, no text or some text.
# Impossible: An empty message being stored or sent.
sub _log
{
	my ($self, $level, @messages) = @_;

	return unless ref($self) && scalar(@messages);

	my $text = join('', grep defined, @messages);
	return unless length($text);
	push @{$self->{'messages'}}, { level => $level, message => $text };

	if(my $logger = $self->{'logger'}) {
		$logger->$level($text);
	}
}

# Major premise: Each of these four helpers logs at its own level.
# Minor premise: They share _log().
# Impossible: A level other than the one named.
sub _debug  { my $self = shift; $self->_log('debug',  @_) }
sub _info   { my $self = shift; $self->_log('info',   @_) }
sub _notice { my $self = shift; $self->_log('notice', @_) }
sub _trace  { my $self = shift; $self->_log('trace',  @_) }

# -- _warn -----------------------------------------------------------------
# Purpose:      Emit a warning through the logger (if set) or via Carp::carp.
# Entry:        A single hashref argument: { warning => 'message text' }.
#               All callers MUST use this structured form -- plain-string calls
#               silently lose the message when no logger is configured.
# Exit:         void
# Side Effects: Calls logger->warn() or carp().
# Major premise: A warning is never lost.
# Minor premise: There is a logger or there is not.
# Impossible: Both the logger and carp being told.
sub _warn
{
	my $self = shift;

	# Parse once; both branches need the same $msg.
	my $params = Params::Get::get_params('warning', @_);
	my $msg    = (ref($params) ? $params->{'warning'} : undef) // join('', grep defined, @_);

	if(defined($self->{'logger'})) {
		$self->{'logger'}->warn($msg);
	} else {
		$self->_log('warn', $msg);
		Carp::carp($msg);
	}
}

# -- _warn_filter ----------------------------------------------------------
# Purpose:      Build a $SIG{__WARN__} handler that drops warnings matching
#               $skip and passes every other warning on to the handler that
#               was active when the filter was built.
# Entry:        $skip -- compiled regex of warnings to drop.
# Exit:         Code reference suitable for "local $SIG{__WARN__} = ...".
# Notes:        A plain "warn" inside a __WARN__ handler bypasses every handler
#               and goes straight to STDERR, so the caller's handler (a logger,
#               Test::Warnings, ...) would never see the warning; hence the
#               explicit call to the previous handler.
# Major premise: Only the expected warning is hidden.
# Minor premise: There may be an earlier handler.
# Impossible: Another warning bypassing that handler.
sub _warn_filter
{
	my $skip = shift;
	my $prev = $SIG{__WARN__};

	return sub {
		return if $_[0] =~ $skip;
		if(ref($prev) eq 'CODE') {
			$prev->(@_);
		} else {
			warn @_;
		}
	};
}

# -- Pure-Perl IP-validation helpers ------------------------------------------
# These are installed into the CGI::Lingua symbol table as is_ipv4() etc. when
# Data::Validate::IP / NetAddr::IP are unavailable (see country()).

# Major premise: It agrees with Data::Validate::IP on what an address is.
# Minor premise: Any string.
# Impossible: Octets above 255, leading zeros or non-ASCII digits.
sub _is_ipv4 {
	my $ip = shift;
	# /a: without it \d also matches non-ASCII digits such as U+0661, which
	# then compare as 0 and make "\x{661}.\x{661}.\x{661}.\x{661}" look valid
	return unless defined($ip) && $ip =~ $QUAD_RE;
	# A leading zero is refused, as Data::Validate::IP does: inet_aton reads
	# "010" as octal 8, while the range checks here would read it as 10
	return !(grep { ($_ > 255) || /^0\d/ } ($1, $2, $3, $4));
}

# RFC 4291 section 2.2 text form, parsed in Perl.  Not Socket::inet_pton: on
# Windows that is Winsock's InetPton, which fails for every address until
# WSAStartup has run, and Perl only runs it when the first socket is made, so
# a CGI script that has not opened a socket saw no IPv6 address as valid.
# Major premise: RFC 4291 text has eight groups.
# Minor premise: "::" stands for one or more, at most once.
# Impossible: More than eight groups.
sub _is_ipv6 {
	my $ip = shift;
	return unless defined($ip) && $ip =~ /:/;

	# A trailing dotted quad ("::ffff:1.2.3.4") stands for the last two groups
	if($ip =~ /^(.*:)(\d{1,3}(?:\.\d{1,3}){3})\z/as) {
		my ($head, $v4) = ($1, $2);
		return 0 unless _is_ipv4($v4);
		$ip = "${head}0:0";
	}
	return 0 unless $ip =~ /^[0-9A-Fa-f:]+\z/;

	# At most one "::", which stands for one or more groups of zeros
	my @halves = split(/::/, $ip, -1);
	return 0 if(scalar(@halves) > 2);
	my $groups = 0;
	for my $half (grep { length } @halves) {
		for my $group (split(/:/, $half, -1)) {
			return 0 unless $group =~ $IPV6_GROUP_RE;
			$groups++;
		}
	}
	return (scalar(@halves) == 2) ? ($groups < $IPV6_GROUPS) : ($groups == $IPV6_GROUPS);
}

# Major premise: LAN addresses have no country.
# Minor premise: A validated IPv4 or IPv6 address.
# Impossible: A private address being looked up.
sub _is_private_ip {
	my $ip = shift;
	return unless defined($ip);
	if($ip =~ /^(\d+)\.(\d+)/) {
		my ($a, $b) = ($1 + 0, $2 + 0);
		return 1 if $a == 10;
		return 1 if $a == 172 && $b >= 16 && $b <= 31;
		return 1 if $a == 192 && $b == 168;
		return 1 if $a == 169 && $b == 254;     # link-local / APIPA
		return 0;
	}
	return 1 if $ip =~ /^fe[89ab][0-9a-f]:/i;  # fe80::/10 link-local
	return 1 if $ip =~ /^f[cd]/i;              # fc00::/7 ULA
	return 0;
}

# Major premise: Loopback addresses have no country.
# Minor premise: A validated address.
# Impossible: A loopback address being looked up.
sub _is_loopback_ip {
	my $ip = shift;
	return unless defined($ip);
	return 1 if $ip eq '::1';
	return $ip =~ /^127\./;
}

=head1 COMMON PITFALLS

=over 4

=item * B<Configuration files and environment variables win over your arguments>

L</new> passes its arguments to L<Object::Configure>.
If a configuration file (C<config_file>) or an environment variable such as
C<CGI__Lingua__supported> sets a value, that value B<replaces> the value you
gave to C<new()>.

Values are replaced, not merged. If you pass C<< supported => ['en', 'fr'] >>
and the configuration file says C<supported: [de]>, the object supports only
C<de>, not C<en>, C<fr> and C<de>.
For nested values (hashes inside hashes) see the rules in L<Object::Configure>.

=item * B<A copy made with C<< $object->new() >> keeps old answers>

When you call C<new()> on an object, the copy starts with every answer that the
original has already worked out. So if the original has already called
L</language>, the copy returns the same language,
even if you give the copy a different C<supported> list:

    my $l = CGI::Lingua->new(supported => ['en', 'fr']);
    print $l->language();             # "French"
    my $copy = $l->new(supported => ['en']);
    print $copy->language();          # still "French"

Make the copy before you call any other method, or create a new object with
C<< CGI::Lingua->new() >>.

=item * B<'Unknown' is not the same as undef>

Some methods return the B<string> C<'Unknown'> and some return C<undef>
when they do not know the answer. C<'Unknown'> is a true value in Perl,
so C<if($l-E<gt>language())> is always true.

    Method                    When it does not know
    ------------------------  -----------------------------
    language()                'Unknown'  (never undef)
    requested_language()      'Unknown'  (never undef)
    sublanguage()             undef
    language_code_alpha2()    undef
    sublanguage_code_alpha2() undef
    country()                 undef  ('Unknown' for EU addresses)
    locale()                  undef
    time_zone()               undef
    translation_file()        undef
    is_rtl()                  0
    text_direction()          'ltr'
    plural_category()         'other'

Always test with C<eq 'Unknown'> or C<defined()>, as the table shows.

C<undef> really is one value, even in list context, so it is safe to build a
hash from the results:

    my %vars = (country => $l->country(), zone => $l->time_zone());
    # $vars{zone} is the time zone even when country() is undef

=item * B<plural_category() returns 'other' when there is no language>

When no supported language was found, C<plural_category(1)> returns
C<'other'>, not C<'one'>. Have an C<'other'> form for every message.
C<plural_category(undef)> dies.

=item * B<C<supported =E<gt> 0> and C<supported =E<gt> ''> count as missing>

A false value for C<supported> is treated as if you did not give it,
so C<new()> dies with "You must give a list of supported languages".

=item * B<Answers are worked out once, then remembered>

The first call to a language method reads C<%ENV> and remembers the answer.
If you change C<%ENV> afterwards, the object does not notice.
Create a new object for each web request.

=item * B<country() reads REMOTE_ADDR when you call it>

Except for objects made by L</from_env($env)>,
C<country()> reads C<$ENV{REMOTE_ADDR}> when you B<call> it,
not when you create the object. In tests, call C<country()> while
C<REMOTE_ADDR> still has the value you want:

    {
        local $ENV{REMOTE_ADDR} = '8.8.8.8';
        my $l = CGI::Lingua->new(supported => ['en']);
        $country = $l->country();    # correct: inside the block
    }

=item * B<A bad header is ignored completely>

If C<HTTP_ACCEPT_LANGUAGE> is longer than 256 characters, or contains a
character that is not allowed (see L</ENCODING>), the whole header is ignored
with a warning. CGI::Lingua then uses the locale (C<LC_ALL>, C<LC_MESSAGES>,
C<LANG>) or the IP address instead.

=item * B<The supported list holds tags, not names>

C<< supported => ['english', 'fr'] >> supports only French: C<'english'> is not a
language tag, so it is dropped (with a warning). Use C<'en'>.

=item * B<Language names are in English>

L</language> returns C<'French'>, not C<'Francais'>, and C<'German'>, not
C<'Deutsch'>. Use L</language_code_alpha2> if you want to show the name in
the language itself.

=item * B<The logger you pass is replaced>

L<Object::Configure> always changes C<logger> into a new L<Log::Abstraction>
object, so C<< $l->{logger} >> is not the object you passed.

=item * B<Whole objects are only cached when REMOTE_ADDR is set>

The answers of an object are read from the cache in L</new>, and written to it
when the object is destroyed, only when C<REMOTE_ADDR> is set.
On the command line, only smaller look-ups (such as code-to-name) are cached.

=item * B<Local geo databases can be out of date>

Old F<GeoIP.dat> files can give the wrong country for some addresses
(see L</country>); use a GeoLite2 database instead.

=back

=head1 ENCODING

CGI::Lingua works with ASCII text. This table shows what each input accepts.

    Input                   Accepted characters        Non-ASCII / UTF-8 / emoji
    ----------------------  -------------------------  -------------------------
    supported               language tags (en, en-gb,   no: entry is ignored,
                            es-419); a plain string     with a warning
                            must be 2-5 chars
    HTTP_ACCEPT_LANGUAGE    A-Z a-z 0-9 - , ; = . *     no: header is ignored
                            space and tab (never CR or
                            LF); max 256 chars
    lang (CGI::Info)        as HTTP_ACCEPT_LANGUAGE     no: parameter is ignored
    LC_ALL, LC_MESSAGES,    A-Z a-z 0-9 _ . - @         no: the variable is
    LANG                                                ignored
    HTTP_USER_AGENT         printable ASCII             no: user agent ignored
                            (0x20-0x7E), max 512 chars
    REMOTE_ADDR             IPv4 or IPv6 address        no: address is rejected
    GEOIP_COUNTRY_CODE      exactly two of A-Z          no: value is ignored
    HTTP_CF_IPCOUNTRY       exactly two of A-Z          no: value is ignored
    translation_file $dir   any, except ".." and NUL    yes, if your file system
                                                        supports it (pass bytes
                                                        encoded as the file
                                                        system expects)
    translation_file $ext   A-Z a-z 0-9 -               no: undef is returned
    plural_category $n      a number                    not applicable

All values that CGI::Lingua returns are plain ASCII: language names
(C<'French'>), country names (C<'Reunion'>), codes and time zone names.
You do not need to decode them.

=head1 CONFIGURATION VARIABLES

Two package variables say where CGI::Lingua looks for files on the local
machine. You do not normally need to change them; tests and unusual
installations can, with C<local>:

=over 4

=item * C<$CGI::Lingua::ZONE_FILE>

The file that L</time_zone> reads when there is no C<REMOTE_ADDR> (command-line
use). The default is F</etc/timezone>. Only a readable regular file is used,
and only its first 256 bytes are read; otherwise L<DateTime::TimeZone> is used.

    local $CGI::Lingua::ZONE_FILE = '/srv/myapp/timezone';

=item * C<@CGI::Lingua::GEOIP_DAT>

The places where L</country> and L</time_zone> look for the legacy MaxMind
F<GeoIP.dat> used by L<Geo::IP>; the first readable regular file is used. The
default is F</usr/share/GeoIP/GeoIP.dat> and F</usr/local/share/GeoIP/GeoIP.dat>
(and F<c:/GeoIP/GeoIP.dat> first, on Windows). A file that L<Geo::IP> cannot
open is skipped with the warning C<"Can't open ... with Geo::IP; not using it">.

    local @CGI::Lingua::GEOIP_DAT = ('/opt/geo/GeoIP.dat');

=item * C<@CGI::Lingua::GEOIP2_MMDB>

The places where L</country> and L</time_zone> look for a MaxMind GeoIP2 or
GeoLite2 database (a F<.mmdb> file); the first readable regular file is used.
The default is F<GeoIP2-City.mmdb>, F<GeoLite2-City.mmdb>,
F<GeoIP2-Country.mmdb> and F<GeoLite2-Country.mmdb>, in that order, in each of
F</var/lib/GeoIP>, F</usr/share/GeoIP> and F</usr/local/share/GeoIP> (and
F<c:/GeoIP> first, on Windows). Only a City database holds time zones.

The file is read with L<IP::Geolocation::MMDB> (fast, needs the libmaxminddb
C library) or, if that is not installed, L<MaxMind::DB::Reader> (pure Perl,
installed with L<GeoIP2::Database::Reader>). If neither is installed the
database is not used. A file that neither can open is skipped with the warning
C<"Can't open ... with IP::Geolocation::MMDB or MaxMind::DB::Reader; not using it">.

    local @CGI::Lingua::GEOIP2_MMDB = ('/srv/geo/GeoLite2-City.mmdb');

=back

=head1 LIMITATIONS

=over 4

=item * B<Scripts come from a small built-in table>

L</script($tag)> knows the common languages and regions, not all of CLDR.

=item * B<language() does not match tags that name a script>

C<zh-Hant> or C<sr-Latn> in C<supported> are found by L</lookup($default)>,
not by L</language>.

=item * B<plural_category() uses embedded CLDR rules, not Locale::CLDR>

The embedded rules cover ~70 languages and truncate fractional C<$n> to an
integer.  For full CLDR v42 accuracy (including fractional forms and
languages not in the table) install and use C<Locale::CLDR> directly.

=item * B<The logger is always a Log::Abstraction object>

The C<logger> argument can be an object with C<warn()>, C<info()> and
C<error()> methods, or any value that L<Object::Configure> accepts (such as an
array reference or a hash reference of options).  In every case
L<Object::Configure> replaces it with a L<Log::Abstraction> object.  An object
that is missing one of the three methods is rejected by L</new>.

=item * B<Regions are matched by name, not by what they contain>

C<es-419> in C<supported> is chosen for a visitor who asks for C<es-419>, but
not for one who asks for C<es-AR>, although Argentina is in Latin America.

=item * B<Whois lookups are slow and unreliable>

Without a GeoIP2 / GeoLite2 database, C<IP::Country>, C<Geo::IP>, or C<Geo::IPfree>, C<country()>
falls back to Whois queries against live RIPE/ARIN/IANA servers.  These can
time out under load.  Install at least one local geo-database module and enable
the CHI cache to avoid this.

=item * B<Private methods are accessible from outside the package>

The C<_*> methods use the naming convention for privacy but Perl does not enforce
it.  C<Sub::Private> or C<Sub::Protected> should be added once all white-box
tests (C<t/function.t>, C<t/extended_tests.t>) are updated to use the public API
exclusively.

=item * B<IPv4-mapped IPv6 addresses are normalised to IPv4>

C<REMOTE_ADDR> values in the form C<::ffff:a.b.c.d> (RFC 4291 section 2.5.5)
are silently rewritten to the embedded C<a.b.c.d> IPv4 address before any
geo-lookup.  This is correct for country detection purposes but means the raw
address string is not preserved in cache keys or log messages.

=item * B<Link-local addresses depend on Data::Validate::IP>

When L<Data::Validate::IP> is installed, a link-local address (C<169.254.x.x>
or C<fe80::/10>) is not treated as private, so L</country> looks it up. Without
that module it is treated as private, and L</country> returns C<undef> at once.

=item * B<EU country code is irresolvable (with one exception)>

IP addresses that Whois reports as country C<EU> are mapped to C<'Unknown'>
unless they fall within Baidu's known subnet (RT-86809).  There is no ISO
3166-1 country code for the European Union.

=item * B<country() does not cache undef results>

When C<country()> cannot determine a country (private IPs, loopback,
unresolvable addresses), it returns C<undef> without storing the result.  A
second call on the same object repeats the full validation pipeline.  This is
intentional: C<country()> reads C<REMOTE_ADDR> at call time rather than at
construction time, so caching C<undef> would return a wrong answer if
C<REMOTE_ADDR> changes between calls.  In practice this is rarely a problem
because C<country()> is called once per request and CGI applications typically
create a fresh object per request.

=back

=head1 AUTHOR

Nigel Horne, C<< <njh at nigelhorne.com> >>

=head1 BUGS

Uses L<I18N::AcceptLanguage> to find the highest priority accepted language.
This means that if you support languages at a lower priority, it may be missed.

Please report any bugs or feature requests to C<bug-cgi-lingua at rt.cpan.org>,
or through the web interface at
L<http://rt.cpan.org/NoAuth/ReportBug.html?Queue=CGI-Lingua>.
I will be notified, and then you'll
automatically be notified of progress on your bug as I make changes.

=head1 SEE ALSO

=over 4

=item * L<Configure an Object at Runtime|Object::Configure>

=item * L<Test Dashboard|https://nigelhorne.github.io/CGI-Lingua/coverage/>

=item * VWF - Versatile Web Framework L<https://github.com/nigelhorne/vwf>

=item * L<HTTP::BrowserDetect>

=item * L<I18N::AcceptLanguage>

=item * L<Locale::Country>

=back

=head1 SUPPORT

This module is provided as-is without any warranty.

You can find documentation for this module with the perldoc command.

    perldoc CGI::Lingua

You can also look for information at:

=over 4

=item * MetaCPAN

L<https://metacpan.org/release/CGI-Lingua>

=item * RT: CPAN's request tracker

L<https://rt.cpan.org/NoAuth/Bugs.html?Dist=CGI-Lingua>

=item * CPANTS

L<http://cpants.cpanauthors.org/dist/CGI-Lingua>

=item * CPAN Testers' Matrix

L<http://matrix.cpantesters.org/?dist=CGI-Lingua>

=item * CPAN Testers Dependencies

L<https://cpandeps.grinnz.com/?dist=CGI-Lingua>

=back

=encoding utf-8

=head1 FORMAL SPECIFICATION

This section describes each method in the Z notation.
You do not need it to use the module.

=head2 Types and state

    [LANGTAG, LANGNAME, CNAME, IPADDR, PATH, ZONE, LOCALE]

    CC2      == { s : seq CHAR | #s = 2 ∧ ran s ⊆ 'a'..'z' }
    LC2      == CC2
    PLURAL   ::= zero | one | two | few | many | other
    GEO      ::= unknown | absent | present
    DIR      ::= ltr | rtl
    RTL_SCRIPTS == { Adlm, Arab, Hebr, Mand, Nkoo, Rohg, Samr, Syrc, Thaa, Yezi }
    script : LANGTAG ⇸ SCRIPT   -- named, else likely for language and region

    ⊥ marks a value that has not been worked out yet (or is undef).

    ┌─ Lingua ──────────────────────────────────────────────────────
    │ supported   : seq LANGTAG
    │ slanguage   : LANGNAME ∪ {Unknown, ⊥}
    │ rlanguage   : LANGNAME ∪ {Unknown, ⊥}
    │ code2       : LC2 ∪ {⊥}
    │ subcode2    : CC2 ∪ {⊥}
    │ variety     : (CC2 ∪ CC3 ∪ M49) ∪ {⊥}
    │ sublanguage : CNAME ∪ {⊥}
    │ country     : CC2 ∪ {Unknown, ⊥}
    │ locale      : LOCALE ∪ {⊥}
    │ timezone    : ZONE ∪ {⊥}
    │ ipc, gip, gipf : GEO
    │ dont_use_ip : 𝔹
    ├───────────────────────────────────────────────────────────────
    │ slanguage ∉ {Unknown, ⊥} ⇒
    │     code2 ≠ ⊥ ∧ (∃ t : ran supported • base(t) = code2)
    │ slanguage = Unknown ⇒ code2 = ⊥ ∧ subcode2 = ⊥ ∧ variety = ⊥
    │ subcode2 ≠ ⊥ ⇒ code2 ≠ ⊥
    │ sublanguage ≠ ⊥ ⇒ variety ≠ ⊥
    │ (slanguage = ⊥) ⇔ (rlanguage = ⊥)
    └───────────────────────────────────────────────────────────────

    request   : ENV ⇸ seq (LANGTAG × ℝ)   -- lang param, Accept-Language or locale
    negotiate : seq (LANGTAG × ℝ) × seq LANGTAG ⇸ LANGTAG
    geo       : IPADDR ⇸ CC2              -- first answer of the geo sources
    official  : CC2 ⇸ LANGTAG             -- official language of a country

    ┌─ Resolve ─────────────────────────────────────────────────────
    │ ΔLingua
    │ env? : ENV
    ├───────────────────────────────────────────────────────────────
    │ slanguage = ⊥
    │ let t == negotiate(request(env?), supported) •
    │   t ≠ ⊥ ⇒ slanguage' = name(base(t)) ∧ code2' = base(t)
    │          ∧ subcode2' = variety(t)
    │   t = ⊥ ∧ ¬ dont_use_ip ∧ official(geo(env?.REMOTE_ADDR)) ∈ ran supported
    │          ⇒ slanguage' = name(official(geo(env?.REMOTE_ADDR)))
    │   otherwise slanguage' = Unknown
    │ rlanguage' ≠ ⊥
    └───────────────────────────────────────────────────────────────

    EnsureResolved ≙ (Resolve ∨ (ΞLingua ∧ slanguage ≠ ⊥))

=head2 new

    ┌─ New ─────────────────────────────────────────────────────────
    │ Lingua'
    │ supported? : LANGTAG ∪ seq LANGTAG
    │ cache? : CACHE ∪ {⊥}
    │ env? : ENV
    ├───────────────────────────────────────────────────────────────
    │ supported? ∈ LANGTAG ⇒ 2 ≤ #supported? ≤ 5
    │ supported' = (if supported? ∈ LANGTAG then ⟨supported?⟩ else supported?)
    │                 ↾ SUPPORTED_TAGS        -- other entries dropped, with a warning
    │ ipc' = gip' = gipf' = unknown
    │ dont_use_ip' = dont_use_ip?             -- never taken from the cache
    │ let ip == untaint_ip(env?.REMOTE_ADDR); saved == decode(cache?(key(ip))) •
    │ (cache? ≠ ⊥ ∧ ip ≠ ⊥ ∧ key(ip) ∈ dom cache?
    │      ∧ (∀ f : dom saved ∩ dom RESTORABLE • saved(f) ∈ RESTORABLE(f)))
    │     ⇒ (∀ f : dom saved ∩ dom RESTORABLE • θLingua'.f = saved(f))
    │ (cache? ≠ ⊥ ∧ ip ≠ ⊥ ∧ key(ip) ∈ dom cache?
    │      ∧ (∃ f : dom saved ∩ dom RESTORABLE • saved(f) ∉ RESTORABLE(f)))
    │     ⇒ key(ip) ∉ dom cache?'            -- poisoned entry removed, with a warning
    │ otherwise
    │     slanguage' = rlanguage' = country' = locale' = timezone' = ⊥
    └───────────────────────────────────────────────────────────────

    RESTORABLE : FIELD ⇸ ℙ seq CHAR
    RESTORABLE ≙ { slanguage, rlanguage, sublanguage ↦ NAME,
                   slanguage_code_alpha2, sublanguage_code_alpha2 ↦ LANGCODE,
                   country ↦ CC2 ∪ {Unknown} }

    NewError ≙ [ supported? = ⊥ ∨ supported? ∉ LANGTAG ∪ seq LANGTAG
                 ∨ (info? ≠ ⊥ ∧ ¬ can(info?, lang) ∧ ¬ can(info?, AUTOLOAD)) ] ⇒ croak

=head2 language

    ┌─ Language ────────────────────────────────────────────────────
    │ EnsureResolved
    │ result! : LANGNAME ∪ {Unknown}
    ├───────────────────────────────────────────────────────────────
    │ result! = slanguage'
    └───────────────────────────────────────────────────────────────

    PreferredLanguage ≙ Language
    Name              ≙ Language

=head2 sublanguage

    ┌─ Sublanguage ─────────────────────────────────────────────────
    │ EnsureResolved
    │ result! : CNAME ∪ {⊥}
    ├───────────────────────────────────────────────────────────────
    │ result! = sublanguage'
    └───────────────────────────────────────────────────────────────

=head2 language_code_alpha2

    ┌─ LanguageCodeAlpha2 ──────────────────────────────────────────
    │ EnsureResolved
    │ result! : LC2 ∪ {⊥}
    ├───────────────────────────────────────────────────────────────
    │ result! = code2'
    │ slanguage' = Unknown ⇒ result! = ⊥
    └───────────────────────────────────────────────────────────────

    CodeAlpha2 ≙ LanguageCodeAlpha2

=head2 sublanguage_code_alpha2

    ┌─ SublanguageCodeAlpha2 ───────────────────────────────────────
    │ EnsureResolved
    │ result! : CC2 ∪ {⊥}
    ├───────────────────────────────────────────────────────────────
    │ result! = subcode2'
    └───────────────────────────────────────────────────────────────

=head2 sublanguage_code

    ┌─ SublanguageCode ─────────────────────────────────────────────
    │ EnsureResolved
    │ result! : (CC2 ∪ CC3 ∪ M49) ∪ {⊥}
    ├───────────────────────────────────────────────────────────────
    │ result! = variety'
    │ -- the region of the matched tag; subcode2' = variety' when it
    │ -- has two letters, and ⊥ otherwise
    └───────────────────────────────────────────────────────────────

=head2 requested_language

    ┌─ RequestedLanguage ───────────────────────────────────────────
    │ EnsureResolved
    │ result! : seq CHAR
    ├───────────────────────────────────────────────────────────────
    │ result! = rlanguage'
    │ -- rlanguage' = name(b) ⁀ " (" ⁀ cname(v) ⁀ ")" when the visitor
    │ -- asked for base b with variety v; name(b) when no variety;
    │ -- Unknown when nothing was asked for.
    └───────────────────────────────────────────────────────────────

=head2 country

    ┌─ Country ─────────────────────────────────────────────────────
    │ ΔLingua
    │ env? : ENV
    │ result! : CC2 ∪ {Unknown, ⊥}
    ├───────────────────────────────────────────────────────────────
    │ country ≠ ⊥ ⇒ result! = country ∧ θLingua' = θLingua
    │ country = ⊥ ⇒
    │   ( env?.GEOIP_COUNTRY_CODE ∈ CC2↑ ⇒ result! = lc(env?.GEOIP_COUNTRY_CODE) )
    │   ( env?.HTTP_CF_IPCOUNTRY ∈ CC2↑ \ {XX} ⇒ result! = lc(env?.HTTP_CF_IPCOUNTRY) )
    │   ( ip = canon(env?.REMOTE_ADDR) ∈ PUBLIC_IP ⇒ result! = norm(geo(ip)) )
    │   ( ip ∉ PUBLIC_IP ⇒ result! = ⊥ )
    │ country' = result!
    │ ipc' ≠ unknown ∨ ipc' = ipc ;  gip' ≠ unknown ∨ gip' = gip
    │ -- norm maps hk ↦ cn, eu ↦ Unknown (or cn for the Baidu subnet),
    │ -- and anything ∉ CC2 ↦ ⊥
    └───────────────────────────────────────────────────────────────

    where CC2↑ is CC2 in upper case, and canon(::ffff:a.b.c.d) = a.b.c.d.

=head2 locale

    ┌─ Locale ──────────────────────────────────────────────────────
    │ ΔLingua
    │ env? : ENV
    │ result! : LOCALE ∪ {⊥}
    ├───────────────────────────────────────────────────────────────
    │ locale ≠ ⊥ ⇒ result! = locale ∧ θLingua' = θLingua
    │ locale = ⊥ ⇒ result! = first ⊥-free of
    │     ⟨ uatag(env?.HTTP_USER_AGENT), browserdetect(env?.HTTP_USER_AGENT),
    │       loc(Country.result!), loc(env?.GEOIP_COUNTRY_CODE) ⟩
    │ result! ≠ ⊥ ⇒ locale' = result!
    └───────────────────────────────────────────────────────────────

=head2 time_zone

    ┌─ TimeZone ────────────────────────────────────────────────────
    │ ΔLingua
    │ env? : ENV
    │ result! : ZONE ∪ {⊥}
    ├───────────────────────────────────────────────────────────────
    │ timezone ≠ ⊥ ⇒ result! = timezone
    │ timezone = ⊥ ∧ env?.REMOTE_ADDR ≠ ⊥ ⇒
    │     result! = first ⊥-free of ⟨ mmdb_tz(ip), geoip_tz(ip), web_tz(ip) ⟩
    │ timezone = ⊥ ∧ env?.REMOTE_ADDR = ⊥ ⇒
    │     result! = first ⊥-free of ⟨ etc_timezone, local_tz ⟩
    │ result! ∉ ZONE ⇒ result! = ⊥
    │ timezone' = result!
    └───────────────────────────────────────────────────────────────

=head2 is_rtl

    ┌─ IsRtl ───────────────────────────────────────────────────────
    │ EnsureResolved
    │ result! : {0, 1}
    ├───────────────────────────────────────────────────────────────
    │ tag? : LANGTAG ∪ {⊥}
    │ result! = 1 ⇔ script(tag? or negotiated) ∈ RTL_SCRIPTS
    └───────────────────────────────────────────────────────────────

=head2 text_direction

    ┌─ TextDirection ───────────────────────────────────────────────
    │ IsRtl
    │ dir! : DIR
    ├───────────────────────────────────────────────────────────────
    │ dir! = (if result! = 1 then rtl else ltr)
    └───────────────────────────────────────────────────────────────

=head2 plural_category

    PLURAL_RULES : LC2 ⇸ (ℕ → PLURAL)
    english == λ n : ℕ • (if n = 1 then one else other)

    ┌─ PluralCategory ──────────────────────────────────────────────
    │ EnsureResolved
    │ n? : ℝ
    │ result! : PLURAL
    ├───────────────────────────────────────────────────────────────
    │ n? ≠ ⊥
    │ code2' = ⊥ ⇒ result! = other
    │ code2' = "pt" ∧ subcode2' = "pt" ⇒ result! = english(trunc n?)
    │ otherwise
    │   code2' ∈ dom PLURAL_RULES ⇒ result! = PLURAL_RULES(code2')(trunc n?)
    │   code2' ∉ dom PLURAL_RULES ∪ {⊥} ⇒ result! = english(trunc n?)
    └───────────────────────────────────────────────────────────────

    PluralError ≙ [ n? = ⊥ ] ⇒ croak

=head2 translation_file

    ┌─ TranslationFile ─────────────────────────────────────────────
    │ EnsureResolved
    │ dir? : PATH ∪ {⊥}
    │ ext? : seq CHAR ∪ {⊥}
    │ files : ℙ PATH                       -- readable regular files
    │ result! : PATH ∪ {⊥}
    ├───────────────────────────────────────────────────────────────
    │ e == (if ext? = ⊥ then "json" else strip_dot(ext?))
    │ (dir? = ⊥ ∨ dir? = ⟨⟩ ∨ ".." ⊆ dir? ∨ NUL ∈ ran dir?
    │     ∨ ¬ (ran e ⊆ ALNUM ∪ {'-'})) ⇒ result! = ⊥
    │ otherwise
    │   cands == ⟨ code2' ⁀ "-" ⁀ subcode2' | subcode2' ≠ ⊥ ⟩ ⁀ ⟨ code2' | code2' ≠ ⊥ ⟩
    │   result! = first p : ran cands • dir? ⁀ "/" ⁀ p ⁀ "." ⁀ e ∈ files
    │             (⊥ if there is none)
    └───────────────────────────────────────────────────────────────

=head1 STATE DIAGRAM

A CGI::Lingua object has several independent parts. Each part starts
empty and is filled in the first time a method needs it.
After that, the part does not change (it is remembered).

Part 1: the language (used by language(), preferred_language(), name(),
sublanguage(), language_code_alpha2(), code_alpha2(),
sublanguage_code_alpha2(), sublanguage_code(), requested_language(),
script(), is_rtl(), text_direction(), content_language(),
language_headers(), plural_category(), translation_file())

                                  new()
                                    |
                                    v
                      +---------------------------+
                      |   LANGUAGE NOT CHECKED    |
                      |   _slanguage = undef      |
                      +---------------------------+
                                    |
                 first call to any language method:
                 take the request (see below) and compare it
                 with the supported list
                                    |
                  +-----------------+------------------+
                  |                                    |
             a match                               no match
                  |                                    |
                  |                      +-------------+-------------+
                  |                      |                           |
                  |               dont_use_ip is false         dont_use_ip
                  |               side effect: country()       is true
                  |               is called (Part 2), and           |
                  |               the country's official            |
                  |               language is tried                 |
                  |                 |               |               |
                  |            supported     not supported          |
                  v                 v               v               v
           +----------------------------+   +------------------------------+
           |          MATCHED           |   |          UNMATCHED           |
           | language() = 'English' ... |   | language() = 'Unknown'       |
           | language_code_alpha2() set |   | language_code_alpha2() undef |
           +----------------------------+   +------------------------------+

        Both MATCHED and UNMATCHED are final: later calls return the same
        answers, even if %ENV changes.

        The request is the first of: the lang param; HTTP_ACCEPT_LANGUAGE;
        the first of LC_ALL, LC_MESSAGES and LANG that is set and not
        empty.  It is read once, by the first method that needs it, which
        may be lookup() or lookup_chain(); they use it too but leave
        Part 1 alone.

Part 2: the country (used by country(), locale(), and the language IP path)

    +----------------------+   country(): REMOTE_ADDR missing, invalid,
    |  COUNTRY NOT KNOWN   |---------------------------------------------+
    |  _country = undef    |   private or loopback, or no source answers |
    +----------------------+<--------------------------------------------+
               |                (returns undef; NOT remembered, so the
               |                 next call tries again)
               | country(): a source gives a valid code
               | side effects: geo modules loaded, sentinels set, value
               |               stored in cache (if any); a code from
               |               GEOIP_COUNTRY_CODE or HTTP_CF_IPCOUNTRY
               |               loads and stores nothing
               v
    +----------------------+
    |    COUNTRY KNOWN     |  later calls return the same value
    |  _country = 'xx'     |  (or 'Unknown' for EU addresses)
    +----------------------+

Part 3: each geo source (GeoIP2 .mmdb, IP::Country, Geo::IP, Geo::IPfree)

    +-----------+  first use: module loads   +-----------+
    |  UNKNOWN  |--------------------------->|  PRESENT  |
    |   (-1)    |                            |    (1)    |
    +-----------+--------------------------->+-----------+
                   first use: module or      +-----------+
                   database is missing ----->|  ABSENT   |
                                             |    (0)    |
                                             +-----------+

Part 4: locale() and time_zone()

    +------------+  locale() / time_zone() finds a value  +------------+
    | NOT KNOWN  |--------------------------------------->|   KNOWN    |
    |  (undef)   |<-------+                               | remembered |
    +------------+        | nothing found: returns undef, +------------+
          |               | stays NOT KNOWN (time_zone()
          +---------------+ also warns)

Part 5: the life of the object

    new() ----------------------> ALIVE ----------------------> DESTROYED
      |   no cache entry, or        ^      object goes out of     side effect:
      |   no REMOTE_ADDR            |      scope (DESTROY)        if cache and
      |                             |                             REMOTE_ADDR are
      +---- valid cache entry ------+                             set, answers
      |     found (the seven answer |                             that the cache
      |     fields restored, each   |                             entry does not
      |     checked; geo sentinels  |                             hold yet are
      |     reset to UNKNOWN; with  |                             added to it
      |     a lang param, only the  |                             (as JSON); the
      |     country is kept)        |                             others are
      |                             |                             left alone
      +---- malformed cache entry --+
      |     found (removed, warned;
      |     answers worked out again)
      |
      +---- REMOTE_ADDR not a valid address: the cache is not used
      |
      +---- bad arguments ---> croak (no object)

    $obj->new() or $obj->new(...) makes a copy in the ALIVE state that
    keeps all the answers of $obj (all parts keep their current state).

    No argument, configuration file or environment variable can set the
    object's private fields (those starting "_"): they are ignored.

=head1 LICENSE AND COPYRIGHT

Copyright 2010-2026 Nigel Horne.

Usage is subject to the GPL2 licence terms.
If you use it,
please let me know.

=cut

1; # End of CGI::Lingua
