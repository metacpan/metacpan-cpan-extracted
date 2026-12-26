package Log::Gate::Primitives;

use v5.40;
# log data is raw bytes of unknown encoding... under unicode_strings \s, \w,
# lc, and /i would read a high byte as a Latin-1 character, so it stays off
no feature 'unicode_strings';
use Ref::Util     qw( is_plain_hashref );
use JSON::MaybeXS ();
use Path::Tiny    qw( path );

=head1 NAME

Log::Gate::Primitives - Named regexp fragments for building patterns out of, from Log-Munger.

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 DESCRIPTION

A named library of regexp fragments... IP, INT, WORD, TIMESTAMP_ISO8601,
and the rest... for composing C<message_regexp> and C<capture_regexp>
patterns without hand-rolling the same sub-patterns. Referenced in a rule
regexp as C<%%%%NAME%%%%>, expanded NON-capturing (wrapped C<(?:...)>),
unlike the offender tokens (SRC/ADDR/HOST/...) which capture under their
name. Compose a capture around one when wanted:
C<(?E<lt>USERE<gt>%%%%USERNAME%%%%)>.

The fragments are L<Log::Munger>'s C<base> primitive library, resolved at
run time (its C<vars> and C<vars_templated>, templated into final
regexps). Log-Munger is a real dependency, but the resolution is lazy...
it happens only the first time a rule actually references a fragment, so a
deployment using only the offender tokens never loads it. The names it
reserves for the offender tokens (SRC/ADDR/HOST/DNS/...) are dropped from
the imported set, so those keep their capturing meaning.

Resolving parses YAML and runs Template Toolkit, so given a directory for it
the result is cached there and reused, by every process given the same one,
until the source changes... see L</configure> and L</primitives>.

=head1 FUNCTIONS

=cut

# the offender tokens of Log::Gate::Tokens... a Log-Munger primitive of the same
# name is dropped so those keep their capturing meaning when
# Log::Gate::Tokens expands a rule regexp, which tries the
# offender tokens first and a fragment only for a name that is not one
my %reserved = map { $_ => 1 } qw( IP4 IP6 ADDR DNS HOST SUBNET SRC DEST );

# the cache file name under the cache dir, shared by every process given it
my $cache_file = 'primitives-cache.json';

# the process-wide memo... resolved once, however many rules ask
my $resolved;

# the cache dir configure was given, remembered so the lazy resolve can read
# and write it. undef for no cache
my $cache_dir;

=head2 configure

Names the directory the resolved map is cached in, without resolving
anything... cheap, so a program can call it at startup and one that never uses
a fragment pays nothing beyond this. It is optional. The
resolve happens later, lazily, the first time a rule reaches for a
fragment (L</primitives>), reading the cache instead of re-parsing YAML
and re-running Template Toolkit when the signature still matches.

    Log::Gate::Primitives::configure( 'cache_dir' => '/var/cache/example' );

=cut

sub configure {
	my (%opts) = @_;

	if ( exists( $opts{cache_dir} ) ) {
		$cache_dir = $opts{cache_dir};
	}

	return;
}

=head2 primitives

Returns the resolved primitive map, a hashref of name to regexp-fragment
string, memoized for the process. The first call resolves... reading the
cache under the configured dir when its signature (the Log-Munger version
and the C<base> file's mtime and size) still matches, else resolving live
and writing the cache best-effort (a unwritable dir just means the next
process resolves again, never a failure). With no configured dir it resolves
live and still memoizes. Dies loudly if Log-Munger can not be loaded or
its C<base> can not be resolved... the fragments are a declared
dependency, so this is the lazy getter L<Log::Gate::Tokens>
expands a fragment through and a failure means a rule that uses a fragment
can not load.

    my $primitives = Log::Gate::Primitives::primitives();

=cut

sub primitives {
	if ( defined($resolved) ) {
		return $resolved;
	}

	my $signature = _signature();
	if ( defined($cache_dir) && defined($signature) ) {
		my $cached = _read_cache( $cache_dir, $signature );
		if ( defined($cached) ) {
			$resolved = $cached;
			return $resolved;
		}
	}

	$resolved = _resolve();

	if ( defined($cache_dir) && defined($signature) ) {
		_write_cache( $cache_dir, $signature, $resolved );
	}

	return $resolved;
} ## end sub primitives

# drops the memo and the configured dir, so a test can exercise the
# resolve/cache path more than once in one process. not used at run time
#
# args:
#   none
#
# returns:
#   nothing
#
# example:
#   Log::Gate::Primitives::_reset();
#   Log::Gate::Primitives::configure( 'cache_dir' => $tmp_dir );
sub _reset {
	$resolved  = undef;
	$cache_dir = undef;
	return;
}

# resolves Log-Munger's base into a flat name -> regexp map, less the
# reserved offender-token names and any var that is not a non-empty plain
# string. dies loudly when Log::Munger will not load or its base will not
# resolve... the fragments are a declared dependency, so a broken one is a
# real error
#
# args:
#   none
#
# returns:
#   a hashref of fragment name to its final regexp string
#
# example:
#   my $map = _resolve();
#   # { 'INT' => '...', 'WORD' => '...', ... }
sub _resolve {
	eval {
		require Log::Munger::RuleFileParser;
		1;
	} or die( 'the primitive fragments need Log::Munger, which could not be loaded... ' . $@ );

	my $rules;
	eval {
		$rules = Log::Munger::RuleFileParser->new->load( 'file' => 'base' );
		1;
	} or die( 'resolving the Log-Munger base primitive library failed... ' . $@ );

	my $vars = ( is_plain_hashref($rules) && is_plain_hashref( $rules->{vars} ) ) ? $rules->{vars} : {};

	my %map;
	foreach my $name ( keys( %{$vars} ) ) {
		next if ( $reserved{$name} );
		my $re = $vars->{$name};
		next if ( ref($re) ne '' || !defined($re) || $re eq '' );
		$map{$name} = $re;
	}

	return \%map;
} ## end sub _resolve

# the source signature... the Log-Munger version plus the base file's
# mtime and size, so a version bump (code change) or a base edit (data
# change) both invalidate the cache. a version that can not be read reads
# as unknown
#
# args:
#   none
#
# returns:
#   the signature string, logmunger:<version>:<mtime>:<size>, or undef when
#   the base file can not be located, which makes primitives skip the cache
#   and resolve live
#
# example:
#   my $signature = _signature();
#   # logmunger:0.0.1:1787443200:48213
sub _signature {
	my $version = eval { require Log::Munger; $Log::Munger::VERSION; };
	if ( !defined($version) || $version eq '' ) {
		$version = 'unknown';
	}

	my $base = eval {
		require File::ShareDir;
		File::ShareDir::dist_dir('Log-Munger') . '/base.yaml';
	};
	if ( !defined($base) || !-f $base ) {
		return undef;
	}

	my ( $size, $mtime ) = ( stat($base) )[ 7, 9 ];
	return join( ':', 'logmunger', $version, $mtime, $size );
} ## end sub _signature

# reads the cache map back when the file is present, parseable, and holds
# the current signature
#
# args:
#   $cache_dir :: the dir the cache file lives in
#   $signature :: the current signature, as _signature gives it
#
# returns:
#   the cached hashref of fragment name to regexp string, or undef when the
#   file is missing, unreadable, not a JSON hash, or holds a different
#   signature, which tells primitives to re-resolve
#
# example:
#   my $cached = _read_cache( '/var/cache/example', $signature );
sub _read_cache {
	my ( $cache_dir, $signature ) = @_;

	my $path = $cache_dir . '/' . $cache_file;
	if ( !-f $path ) {
		return undef;
	}

	my $text = eval { path($path)->slurp_raw; };
	if ( !defined($text) ) {
		return undef;
	}

	# the fragments are character strings (a primitive like MONTH holds a
	# ä), so the cache is UTF-8 bytes read raw and decoded utf8, symmetric
	# with the write... decoding with out utf8 would turn each ä into two
	# Latin-1 characters and the fragment would no longer match
	my $decoded = eval { JSON::MaybeXS->new->utf8->decode($text); };
	if (   !is_plain_hashref($decoded)
		|| !defined( $decoded->{signature} )
		|| $decoded->{signature} ne $signature
		|| !is_plain_hashref( $decoded->{primitives} ) )
	{
		return undef;
	}

	return $decoded->{primitives};
} ## end sub _read_cache

# writes the resolved map and its signature to the cache, best-effort... a
# unwritable dir or a failed write is swallowed, the resolution having
# already succeeded, so the only cost is the next process resolving again.
#
# the write is atomic: Path::Tiny's spew writes to a uniquely-named temp file
# in the same directory, then renames it over the target. rename(2) within one
# filesystem is atomic, so a reader opens the whole old file or the whole new
# one, never a half write, and concurrent processes just race to be last, each
# leaving a complete file
#
# args:
#   $cache_dir :: the dir to write the cache file in... nothing is written
#                 when it is not a existing directory
#   $signature :: the signature to stamp on it, as _signature gives it
#   $map       :: the hashref of fragment name to regexp string to cache
#
# returns:
#   nothing
#
# example:
#   _write_cache( '/var/cache/example', $signature, $resolved );
sub _write_cache {
	my ( $cache_dir, $signature, $map ) = @_;

	if ( !-d $cache_dir ) {
		return;
	}

	my $path = $cache_dir . '/' . $cache_file;
	# utf8-encode to bytes and write raw, so a fragment carrying a non-ASCII
	# character (MONTH's ä) round-trips through the read
	my $text
		= eval { JSON::MaybeXS->new->canonical->utf8->encode( { 'signature' => $signature, 'primitives' => $map } ); };
	if ( !defined($text) ) {
		return;
	}

	eval { path($path)->spew_raw($text); };

	return;
} ## end sub _write_cache

1;
