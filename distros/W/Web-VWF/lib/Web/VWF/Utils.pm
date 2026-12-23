package Web::VWF::Utils;

# Usage is subject to the GPL2 licence terms.
# njh@nigelhorne.com

=encoding utf-8

=head1 NAME

Web::VWF::Utils - Assorted subroutines for VWF

=head1 DESCRIPTION

Utility module for cache management and geospatial calculations.
Provides cross-driver cache initialization and Haversine formula implementation.

=head1 SYNOPSIS

	use Web::VWF::Utils;	# create_disc_cache, create_memory_cache, distance

	my $cache = create_memory_cache(config => $config, logger => $logger, namespace => 'example');
	my $miles = distance(51.5, -0.1, 48.9, 2.4, 'M');

=head1 VERSION

Version 0.005.1

=cut

use version; our $VERSION = version->declare('0.005.1');

use v5.20;
use strict;
use warnings;
use feature qw(signatures);
no warnings qw(experimental::signatures);

use Exporter qw(import);
our @EXPORT = qw(create_disc_cache create_memory_cache distance);
our @EXPORT_OK = qw(redact_config env_cache_dir log_environment);

use CHI;
use DBI;
use Error::Simple;
use Module::Runtime qw(require_module);	# Safe dynamic loading; avoids string eval
use Params::Get 0.13;
use Try::Tiny;
use Carp qw(croak carp);
use File::Path qw(make_path);
use Readonly;
use Scalar::Util qw(looks_like_number reftype);
use Math::Trig qw(deg2rad rad2deg asin great_circle_distance);

# Constants for distance calculations
use constant {
	EARTH_RADIUS_MILES => 3959,
	EARTH_RADIUS_KM => 6371,
	EARTH_RADIUS_NM => 3440,
	KM_PER_MILE => 1.609344,
	NM_PER_MILE => 0.8684
};

=head1 SUBROUTINES/METHODS

=head2 FORMAL SPECIFICATION

	[STRING, HASH, LOGGER, CHI_CACHE, COORDINATE]

	CacheConfig ::= ⟨⟨ driver : STRING;
					 servers : seq STRING;
					 root_dir : STRING;
					 connect : STRING ⟩⟩

	CacheArgs ::= ⟨⟨ config : HASH;
					logger : LOGGER;
					namespace : STRING;
					root_dir : STRING ⟩⟩

	Point ::= ⟨⟨ latitude : COORDINATE;
				longitude : COORDINATE ⟩⟩
	where
	  latitude ∈ {x : ℝ | -90 ≤ x ≤ 90} ∧
	  longitude ∈ {x : ℝ | -180 ≤ x ≤ 180}

	Unit ::= K | N | M

	CreateCache : CacheArgs → CHI_CACHE

	∀ args : CacheArgs •
	  let driver == args.config.driver ∨ default_driver •
	  validate_driver_config(driver, args.config) ∧
	  ∃ cache : CHI_CACHE • cache = CHI.new(build_chi_args(driver, args))

	Distance : Point × Point × Unit → ℝ₊

	∀ p1, p2 : Point; u : Unit •
	  let d == great_circle_distance(p1, p2) •
	  d ≥ 0 ∧
	  (u = K ⟹ result = d × 1.609344) ∧
	  (u = N ⟹ result = d × 0.8684) ∧
	  (u = M ⟹ result = d)

=head2 create_disc_cache

Initialize a disc-based cache using the CHI module.
Supports multiple cache drivers, including BerkeleyDB, DBI, and Redis.

Parameters:
- config: Configuration hash reference (required)
- logger: Logger object (optional)
- namespace: Cache namespace (optional)
- root_dir: Root directory override (optional)

File-based drivers store their files in $CACHEDIR, or failing that $CACHE_DIR,
when either is set (the directory is created if need be); otherwise in the
first of $root_dir, the root_dir argument and the configured root_dir.
When a file-based driver uses the root_dir argument, it must name an existing
writable directory.

Returns: CHI cache object

=head3 API SPECIFICATION

=head4 INPUT

	{
		config => { type => 'hashref' },
		logger => { type => 'object', can => 'debug', optional => 1 },
		namespace => { type => 'string', optional => 1 },
		root_dir => { type => 'string', optional => 1, semantic => 'directory' },
	}

=head4 OUTPUT

	{ type => 'object' }

=cut

sub create_disc_cache {
	my $args = Params::Get::get_params(undef, @_);
	return _create_cache('disc_cache', $args);
}

=head2 create_memory_cache

Initialize a memory-based cache using the CHI module.
Supports multiple cache drivers, including SharedMem, Memory, and Redis.

Parameters:
- config: Configuration hash reference (required)
- logger: Logger object (optional)
- namespace: Cache namespace (optional)
- root_dir: Root directory override (optional)

Returns: CHI cache object

=head3 API SPECIFICATION

=head4 INPUT

	{
		config => { type => 'hashref' },
		logger => { type => 'object', can => 'debug', optional => 1 },
		namespace => { type => 'string', optional => 1 },
		root_dir => { type => 'string', optional => 1 },
	}

=head4 OUTPUT

	{ type => 'object' }

=cut

sub create_memory_cache {
	my $args = Params::Get::get_params(undef, @_);
	return _create_cache('memory_cache', $args);
}

# Private helper functions

sub _create_cache($cache_type, $args) {
	my $config = $args->{'config'};
	throw Error::Simple('config is not optional') unless($config);

	_validate_cache_config($config, $cache_type);

	my $logger = $args->{'logger'};
	my $cache_config = $config->{$cache_type} || {};
	my $driver = $cache_config->{driver};

	# Set default driver with fallback strategy
	unless (defined $driver) {
		$driver = _get_default_driver($cache_type, $logger);
		if ($logger) {
			$logger->info("No driver specified for $cache_type, using $driver");
		}
	}

	# Validate driver is available
	unless (_is_driver_available($driver)) {
		my $fallback = _get_fallback_driver($cache_type);
		if ($logger) {
			$logger->warn("CHI driver $driver not available, falling back to $fallback");
		}
		$driver = $fallback;
	}

	# Build CHI arguments
	my %chi_args = _build_chi_args($driver, $cache_config, $args, $logger, $cache_type);

	# Create cache with error handling
	my $cache;
	try {
		$cache = CHI->new(%chi_args);
	} catch {
		my $error = "Failed to create $cache_type cache with driver $driver: $_";
		$logger->error($error) if $logger;
		throw Error::Simple($error);
	};

	return $cache;
}

sub _validate_cache_config($config, $cache_type) {
	return unless exists $config->{$cache_type};

	my $cache_config = $config->{$cache_type};
	croak('Cache configuration must be a hash reference')
		unless ref($cache_config) eq 'HASH';

	# Validate driver if specified
	if (exists $cache_config->{driver}) {
		my $driver = $cache_config->{driver};
		my @valid_drivers = qw(Memory BerkeleyDB DBI Redis Memcached SharedMem File Null);
		croak "Invalid driver '$driver'. Valid drivers: " . join(', ', @valid_drivers)
			unless grep { $_ eq $driver } @valid_drivers;
	}

	# Validate numeric parameters
	for my $param (qw(port shm_size max_size)) {
		next unless exists $cache_config->{$param};
		my $value = $cache_config->{$param};
		# \z rather than $: "80\n" must not pass as a number
		croak "$param must be a positive integer"
			unless defined $value && $value =~ /\A\d+\z/ && $value > 0;
	}

	# Validate port range
	if (exists $cache_config->{port}) {
		my $port = $cache_config->{port};
		croak('Port must be between 1 and 65535')
			unless $port >= 1 && $port <= 65535;
	}

	# Validate memory parameters
	if(exists($cache_config->{'datastore'}) && exists($cache_config->{'global'}) && $cache_config->{'driver'}) {
		# CHI catches this as well, but putting it here helps to track the error
		croak('Memory cache cannot have both global and datastore');
	}
}

sub _get_default_driver($cache_type, $logger) {
	# Allow override for testing
	my $env_var = 'TEST_' . uc($cache_type) . '_DRIVER';
	return $ENV{$env_var} if $ENV{$env_var};

	# Production defaults
	return $cache_type eq 'disc_cache' ? 'BerkeleyDB' : 'Memory';
}

sub _get_fallback_driver($cache_type) {
	return $cache_type eq 'disc_cache' ? 'File' : 'Memory';
}

sub _is_driver_available($driver) {
	return 1 if $driver =~ /^(Memory|Null)$/;

	my %driver_modules = (
		'DBI' => 'CHI::Driver::DBI',
		'BerkeleyDB' => 'CHI::Driver::BerkeleyDB',
		'File' => 'CHI::Driver::File',
		'Memcached' => 'CHI::Driver::Memcached',
		'SharedMem' => 'CHI::Driver::SharedMem',
		'Redis' => 'CHI::Driver::Redis'
	);

	return 1 unless exists $driver_modules{$driver};

	if($driver_modules{$driver}->can('new')) {
		return 1;
	}
	# SECURITY - string-eval elimination:
	#   eval "require $module_name" is a string eval; if $driver ever escaped
	#   the hash-key whitelist (e.g. through a future regression in the caller),
	#   it could execute arbitrary code.  A block eval with require_module() is
	#   semantically identical but has no string-eval surface.
	eval { require_module($driver_modules{$driver}) };
	if($@) {
		return 0;
	}
	$driver_modules{$driver}->import();
	return 1;
}

sub _build_chi_args($driver, $cache_config, $args, $logger, $cache_type) {
	my %chi_args = (
		driver => $driver,
		namespace => $args->{'namespace'} || 'default'
	);

	# Configure error handling
	if ($logger && $logger->can('error')) {
		$chi_args{on_get_error} = sub { $logger->warn("Cache get error: $_[0]") };
		$chi_args{on_set_error} = sub { $logger->error("Cache set error: $_[0]") };
	} else {
		$chi_args{on_get_error} = 'warn';
		$chi_args{on_set_error} = 'die';
	}

	# Driver-specific configuration
	if ($driver eq 'Redis') {
		_configure_redis(\%chi_args, $cache_config, $args, $logger);
	} elsif ($driver eq 'DBI') {
		_configure_dbi(\%chi_args, $cache_config, $args, $logger);
	} elsif ($driver eq 'SharedMem') {
		_configure_shared_memory(\%chi_args, $cache_config, $args);
	} elsif ($driver eq 'Memory') {
		_configure_memory(\%chi_args, $cache_config);
	} elsif ($driver eq 'Memcached') {
		_configure_memcached(\%chi_args, $cache_config, $args, $logger);
	} elsif ($driver !~ /^(Null)$/) {
		_configure_file_based(\%chi_args, $cache_config, $args);
	}

	return %chi_args;
}

sub _configure_redis($chi_args, $config, $args, $logger) {
	# Parse server configuration
	my @servers = _parse_server_config($config, $logger);
	if (@servers) {
		$chi_args->{servers} = \@servers;
		$chi_args->{server} = $servers[0];	# Primary server
	}

	# Redis-specific options with sensible defaults
	$chi_args->{redis_options} = {
		reconnect => $config->{reconnect} || 60,
		every => $config->{every} || 1_000_000,
		encoding => $config->{encoding} || 'utf8',
		%{$config->{redis_options} || {}}
	};
}

sub _configure_dbi($chi_args, $config, $args, $logger) {
	my $connect_string = $config->{connect};
	croak "DBI driver requires 'connect' parameter" unless $connect_string;

	my $dbh;
	try {
		$dbh = DBI->connect($connect_string, '', '', {
			RaiseError => 1,
			PrintError => 0,
			AutoCommit => 1
		});
	} catch {
		my $error = "Failed to connect to database: $_";
		$logger->error($error) if $logger;
		croak $error;
	};

	# CHI::Driver::DBI uses the namespace in the table's name.
	# Keep to letters, digits and underscores, otherwise tools such as
	# Database::BI can't open it
	$chi_args->{namespace} =~ s/\W/_/g;
	$chi_args->{dbh} = $dbh;
	$chi_args->{create_table} = $config->{create_table} // 1;
}

sub _configure_shared_memory($chi_args, $config, $args) {
	$chi_args->{shm_key} = $args->{'shm_key'} || $config->{shm_key}
		|| croak "SharedMem driver requires 'shm_key' parameter";

	$chi_args->{shm_size} = $args->{'shm_size'} || $config->{shm_size} || 16 * 1024;
	$chi_args->{max_size} = $args->{'max_size'} || $config->{max_size} || 1024;
}

sub _configure_memory($chi_args, $config)
{
	if(exists $config->{'global'}) {
		$chi_args->{'global'} = $config->{'global'};
	} else {
		$chi_args->{'datastore'} = {};
	}
}

sub _configure_memcached($chi_args, $config, $args, $logger) {
	my @servers = _parse_server_config($config, $logger);
	if (@servers) {
		$chi_args->{servers} = \@servers;
	} else {
		# Default to localhost
		$chi_args->{servers} = ['127.0.0.1:11211'];
		$logger->debug('Using default Memcached server: 127.0.0.1:11211') if $logger;
	}
}

=head2 env_cache_dir

The directory that the environment says the caches are to be kept in: the value
of C<$CACHEDIR> or, if that is unset or empty, of C<$CACHE_DIR>.  Returns undef
when neither is set.  File-based cache drivers use it in preference to
C<root_dir>, which lets an administrator keep the caches outside the site; it is
created if it does not exist.  It is exported on request.

	use Web::VWF::Utils qw(env_cache_dir);
	my $dir = env_cache_dir();

=head3 API SPECIFICATION

=head4 INPUT

	{}

=head4 OUTPUT

	{ type => 'string', optional => 1 }

=cut

# Where the environment says the caches go: $CACHEDIR, or failing that
# $CACHE_DIR, so that an administrator can put them somewhere better than the
# site's own directory without editing any configuration.  Undef when neither
# is set, or when they are empty.
sub env_cache_dir() {
	foreach my $name (qw(CACHEDIR CACHE_DIR)) {
		my $dir = $ENV{$name};
		return $dir if(defined($dir) && length($dir));
	}
	return;
}

sub _configure_file_based($chi_args, $config, $args) {
	# $CACHEDIR / $CACHE_DIR come first: they are set deliberately for the
	# cache, whereas $root_dir names the whole site and so used to drag the
	# caches (Berkeley DB files and all) into the site's own directory.
	my $env_dir = env_cache_dir();
	if(defined($env_dir)) {
		# Unlike the other sources this directory is not expected to have been
		# made already: it is the one an administrator chose for the purpose
		make_path($env_dir) unless(-d $env_dir);
	}
	my $root_dir = $env_dir || $ENV{'root_dir'} || $args->{'root_dir'} || $config->{root_dir} || $args->{'config'}->{root_dir};

	croak "File-based cache drivers require 'root_dir' parameter" unless $root_dir;
	croak "Root directory '$root_dir' does not exist or is not writable"
		unless -d $root_dir && -w $root_dir;

	$chi_args->{root_dir} = $root_dir;
}

sub _parse_server_config($config, $logger) {
	# Handle host/server naming inconsistency
	my $server_config = $config->{server} || $config->{host};
	return () unless $server_config;

	my @servers;
	for my $server_entry (split /,/, $server_config) {
		$server_entry =~ s/^\s+|\s+$//g;	# trim whitespace

		# If no port specified, add default port
		unless ($server_entry =~ /:/) {
			my $port = $config->{port} || croak "Port not specified for server '$server_entry'";
			$server_entry .= ":$port";
		}

		# Validate server format
		if ($server_entry =~ /\A([a-zA-Z0-9.-]+):(\d+)\z/) {
			my $port = $2;
			croak "Invalid port number: $port" unless $port > 0 && $port <= 65535;
			push @servers, $server_entry;
			$logger->debug("Added server: $server_entry") if $logger;
		} else {
			croak "Invalid server format: '$server_entry' (expected host:port)";
		}
	}

	return @servers;
}

=head2 redact_config

A copy of a configuration, safe to write to a log: the value of any key whose
name contains C<secret>, C<password>, C<passwd>, C<key>, C<token>,
C<credential>, C<cookie> or C<authorization> is replaced by C<[REDACTED]>, at any depth.  The original is not
changed.  Debug logs get pasted into bug reports, and the configuration holds
the CSRF secret, the reCAPTCHA secret and the DKIM key path.

=head3 API SPECIFICATION

=head4 INPUT

	{ config => { type => [ 'hashref', 'arrayref', 'string', 'undef' ] } }

=head4 OUTPUT

	{ type => [ 'hashref', 'arrayref', 'string', 'undef' ] }	# a plain, unblessed copy

=cut

Readonly::Scalar my $REDACTED => '[REDACTED]';
Readonly::Scalar my $MAX_REDACT_DEPTH => 20;	# Stops a self-referencing configuration looping forever

sub redact_config($config, $depth = 0) {
	return '[TOO DEEP]' if($depth > $MAX_REDACT_DEPTH);

	if(ref($config) eq 'ARRAY') {
		return [ map { redact_config($_, $depth + 1) } @{$config} ];
	}
	if((reftype($config) // '') eq 'HASH') {
		my %copy;
		foreach my $key (keys %{$config}) {
			$copy{$key} = ($key =~ /secret|passw(?:or)?d|key|token|credential|cookie|authorization/i)
				? $REDACTED
				: redact_config($config->{$key}, $depth + 1);
		}
		return \%copy;
	}

	return $config;
}

=head2 log_environment

Writes the environment to a logger at debug level, one C<NAME=value> line for
each variable in name order, with the values that L</redact_config> would hide
replaced.  It is exported on request.  Only the name of a variable is looked at,
so a secret held in a variable with an innocent name is still written.

	use Web::VWF::Utils qw(log_environment);
	log_environment($logger);

=head3 API SPECIFICATION

=head4 INPUT

	{ logger => { type => 'object' } }	# with a debug() method

=head4 OUTPUT

	{ type => 'undef' }

=cut

sub log_environment($logger) {
	my $env = redact_config(\%ENV);

	foreach my $name (sort keys %{$env}) {
		$logger->debug("$name=", $env->{$name} // '');
	}
	return;
}

=head2 distance

Calculate the great circle distance between two points on Earth using the Haversine formula.
More accurate than the original implementation, especially for short distances.

Parameters:
- lat1, lon1: Latitude and longitude of first point (decimal degrees)
- lat2, lon2: Latitude and longitude of second point (decimal degrees)
- unit: 'K' for kilometers, 'N' for nautical miles, 'M' or undef for statute miles

Returns: Distance in specified units

Throws: Error on invalid input parameters

=cut

sub distance($lat1, $lon1, $lat2, $lon2, $unit = 'M') {
	# Input validation
	for my $coord_ref ([\$lat1, 'lat1'], [\$lon1, 'lon1'], [\$lat2, 'lat2'], [\$lon2, 'lon2']) {
		my ($coord, $name) = @$coord_ref;
		croak "$name must be defined" unless defined $$coord;
		# NaN looks like a number but fails every range test, so would slip through
		croak "$name must be numeric" unless looks_like_number($$coord) && ($$coord == $$coord);
	}

	# Range validation
	croak('Latitude must be between -90 and 90 degrees')
		if abs($lat1) > 90 || abs($lat2) > 90;
	croak('Longitude must be between -180 and 180 degrees')
		if abs($lon1) > 180 || abs($lon2) > 180;

	# Validate unit before any shortcut, so that a bad unit is always reported
	$unit = uc($unit || 'M');
	croak "Unknown unit '$unit'. Use 'K', 'N', or 'M'"
		unless $unit =~ /\A[KNM]\z/;

	# Handle identical points
	return 0 if $lat1 == $lat2 && $lon1 == $lon2;

	# Use optimized calculation with appropriate radius
	my $radius = $unit eq 'K' ? EARTH_RADIUS_KM :
				 $unit eq 'N' ? EARTH_RADIUS_NM :
				 EARTH_RADIUS_MILES;

	# Haversine formula
	my $dlat = deg2rad($lat2 - $lat1);
	my $dlon = deg2rad($lon2 - $lon1);
	my $a = sin($dlat/2)**2 + cos(deg2rad($lat1)) * cos(deg2rad($lat2)) * sin($dlon/2)**2;
	# Rounding can push $a fractionally above 1 for near-antipodal points,
	# and Math::Trig::asin() then returns a Math::Complex rather than a number
	$a = 1 if $a > 1;
	my $c = 2 * asin(sqrt($a));

	return $radius * $c;
}

1;

__END__

=head1 AUTHOR

Nigel Horne, C<< <njh at nigelhorne.com> >>

=head1 BUGS

Please report any bugs or feature requests to the author.

=head1 SUPPORT

You can find documentation for this module with the perldoc command.

    perldoc Web::VWF::Utils

=head1 LICENSE AND COPYRIGHT

Usage is subject to the GPL2 licence terms.

=head1 SEE ALSO

L<CHI>, L<Math::Trig>, L<DBI>

=cut
