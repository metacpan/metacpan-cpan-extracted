package Monitoring::Sneck::DangerNoodle::Target;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Exporter 'import';
use JSON                                   ();
use Monitoring::Sneck::DangerNoodle::Names qw(strip_error);

our @EXPORT_OK = qw(
	compile_patterns patterns_match validate_patterns pattern_errors scope_errors instance_matches compile_targets
	validate_vars compile_vars var_values
);

# The job, cron, and template target columns, and the key each uses for
# instance_matches.
our @TARGET_FIELDS = qw(slug_targets group_targets instance_targets os_targets os_release_targets kernel_targets);
our %TARGET_KEYS   = (
	slug_targets       => 'slugs',
	group_targets      => 'groups',
	instance_targets   => 'instances',
	os_targets         => 'os',
	os_release_targets => 'os_releases',
	kernel_targets     => 'kernels',
);

# The instance patterns of a waiver or vulnerability exception.
our @SCOPE_FIELDS = qw(slugs groups instances os os_releases kernels);

# Fields matched against free form text, such as "Debian GNU/Linux 13
# (trixie)", instead of names. Their whole patterns may be any string.
our %TEXT_FIELDS = map { $_ => 1 } qw(
	os os_releases kernels agent_versions virtualizations hosts
	os_targets os_release_targets kernel_targets
);

=head1 NAME

Monitoring::Sneck::DangerNoodle::Target - matches names against whole name, glob, and regex patterns

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Monitoring::Sneck::DangerNoodle::Target qw(patterns_match instance_matches);

    patterns_match( [ 'web*', '/^db-\d+$/' ], 'web-01' );    # 1

    instance_matches(
        {
            slugs       => ['www'],
            groups      => ['web'],
            instances   => [],
            os_releases => ['FreeBSD 14.*'],
        },
        {
            slug       => 'www',
            group      => 'web',
            groups     => [ 'dmz', 'freebsd' ],
            instance   => 'web-01',
            os         => 'freebsd',
            os_release => 'FreeBSD 14.3-RELEASE-p4',
            kernel     => '14.3-RELEASE-p4',
        }
    );

=head1 PATTERNS

Each pattern is one of the following.

- regex :: Starts and ends with C</>, such as C</^web-\d+$/>.

- glob :: Contains a C<*>, which matches anything, such as C<web-*>.

- whole name :: Anything else. Must match exactly.

An array of patterns matches if any one of them matches. An empty or
undef array matches everything.

Whole names must be valid names, except for the OS, OS release, and
kernel, which are matched as text. Those may be any string, such as
C<Debian GNU/Linux 13 (trixie)>.

=head1 FUNCTIONS

=head2 validate_patterns

Checks an array ref of patterns. Dies listing every bad one. A pattern is
bad if it is not a defined string, is empty, or is a regex that does not
compile. Whole names must also be valid names, unless the second arg
is true, meaning they are matched as text.

    validate_patterns( [ 'web*', '/^db/' ] );
    validate_patterns( ['Debian GNU/Linux 13 (trixie)'], 1 );

=cut

sub validate_patterns {
	my ( $patterns, $text ) = @_;

	return 1 if !defined($patterns);

	if ( ref($patterns) ne 'ARRAY' ) {
		die('patterns must be a array');
	}

	my @errors;
	foreach my $pattern ( @{$patterns} ) {
		if ( !defined($pattern) || ref($pattern) || $pattern eq '' ) {
			push( @errors, 'empty or non-string pattern' );
			next;
		}
		eval { _compile_pattern( $pattern, $text ); };
		if ($EVAL_ERROR) {
			push( @errors, strip_error($EVAL_ERROR) );
		}
	} ## end foreach my $pattern ( @{$patterns} )

	if ( defined( $errors[0] ) ) {
		die( join( "\n", @errors ) );
	}

	return 1;
} ## end sub validate_patterns

# _compile_pattern
#
# Turns a single pattern into a compiled regex. Regexes have their
# surrounding slashes removed, globs have each * turned into .* with the
# rest quoted, and whole names are quoted and anchored.
#
# Args...
#   - pattern :: A pattern string, such as 'web-01', 'web*', or '/^web/'.
#   - text :: If true, a whole name may be any string instead of a valid
#     name, for matching text such as a OS release.
#
# Returns a qr// object. Dies if a regex does not compile, a regex is
# empty, or a whole name is not a valid name and text is false.
#
# Examples...
#   _compile_pattern('web*');                      # qr/\Aweb.*\z/
#   _compile_pattern('/^web/');                    # qr/^web/
#   _compile_pattern('web-01');                    # qr/\Aweb\-01\z/
#   _compile_pattern( 'FreeBSD 14.3-RELEASE', 1 ); # qr/\AFreeBSD\ 14\.3\-RELEASE\z/
sub _compile_pattern {
	my ( $pattern, $text ) = @_;

	if ( length($pattern) >= 2 && $pattern =~ /\A\/(.*)\/\z/s ) {
		my $regex_string = $1;
		if ( $regex_string eq '' ) {
			die( 'regex pattern "' . $pattern . '" is empty' );
		}
		my $regex = eval { qr/$regex_string/ };
		if ( !defined($regex) ) {
			die( 'regex pattern "' . $pattern . '" does not compile: ' . $EVAL_ERROR );
		}
		return $regex;
	} ## end if ( length($pattern) >= 2 && $pattern =~ ...)

	if ( $pattern =~ /\*/ ) {
		my @glob_parts   = split( /\*/, $pattern, -1 );
		my @quoted_parts = map { quotemeta($_) } @glob_parts;
		my $regex_string = join( '.*', @quoted_parts );
		return qr/\A$regex_string\z/;
	}

	require Monitoring::Sneck::DangerNoodle::Names;
	if ( !$text && !Monitoring::Sneck::DangerNoodle::Names::valid_name($pattern) ) {
		die( '"' . $pattern . '" is not a valid name, glob, or regex' );
	}

	return qr/\A\Q$pattern\E\z/;
} ## end sub _compile_pattern

=head2 pattern_errors

Checks pattern array columns in a hash ref of values, defaulting missing
ones to empty arrays. Returns a list of errors, empty if all is well.

- values :: Hash ref of column values, changed in place. A column that
is not a array is set to a empty one.

- fields :: Array ref of the columns to check.

- text :: If true, patterns are matched as text instead of whole names,
as for L</validate_patterns>. Otherwise it goes by C<%TEXT_FIELDS>, the
fields matched as text, such as C<os> and C<kernel_targets>.

    my @errors = pattern_errors( \%values, [ 'checks', 'controls' ] );

=cut

sub pattern_errors {
	my ( $values, $fields, $text ) = @_;

	my @errors;
	foreach my $key ( @{$fields} ) {
		$values->{$key} //= [];
		if ( ref( $values->{$key} ) ne 'ARRAY' ) {
			push( @errors, '"' . $key . '" must be a array' );
			$values->{$key} = [];
			next;
		}
		eval { validate_patterns( $values->{$key}, $text // $TEXT_FIELDS{$key} ); };
		push( @errors, strip_error($EVAL_ERROR) ) if $EVAL_ERROR;
	} ## end foreach my $key ( @{$fields} )

	return @errors;
} ## end sub pattern_errors

=head2 scope_errors

Checks the instance scope of a waiver or vulnerability exception, the
instance scope fields, C<slugs>, C<groups>, C<instances>, C<os>,
C<os_releases>, and C<kernels>, plus C<vars>, in a hash ref of values,
defaulting missing ones to empty. Returns a list of errors, empty if
all is well.

    my @errors = scope_errors( \%values );

=cut

sub scope_errors {
	my ($values) = @_;

	my @errors = pattern_errors( $values, \@SCOPE_FIELDS );
	$values->{vars} //= {};
	eval { validate_vars( $values->{vars} ); };
	push( @errors, strip_error($EVAL_ERROR) ) if $EVAL_ERROR;

	return @errors;
} ## end sub scope_errors

=head2 compile_patterns

Compiles an array ref of patterns into an array ref of regexes. Returns
undef for an empty or undef array, meaning match everything. Dies if any
pattern is bad. The second arg is the same as for
L</validate_patterns>.

    my $compiled = compile_patterns( [ 'web*', 'db-01' ] );
    my $releases = compile_patterns( ['FreeBSD 14.*'], 1 );

=cut

sub compile_patterns {
	my ( $patterns, $text ) = @_;

	if ( !defined($patterns) || !defined( $patterns->[0] ) ) {
		return undef;
	}

	validate_patterns( $patterns, $text );

	return [ map { _compile_pattern( $_, $text ) } @{$patterns} ];
} ## end sub compile_patterns

=head2 compile_targets

Validates and compiles the target columns of a job, cron, or template
into the hash ref L</instance_matches> takes. Dies listing every
problem.

Takes a hash ref with any of C<slug_targets>, C<group_targets>,
C<instance_targets>, C<os_targets>, C<os_release_targets>, and
C<kernel_targets>, each an array ref of patterns, C<var_targets>, a
hash ref as L</compile_vars> takes, compiled into C<vars>,
C<inventory_targets>, which is only validated, plus
C<group_targets_primary_only> and C<needs_reboot>.

Returns a hash ref with the keys L</instance_matches> takes, less
C<inventory>.

    my $compiled = compile_targets( { group_targets => ['web'], os_targets => ['freebsd'] } );

=cut

sub compile_targets {
	my ($values) = @_;

	my %compiled = (
		primary_only => $values->{group_targets_primary_only},
		needs_reboot => 0,
	);
	if ( $values->{needs_reboot} ) {
		$compiled{needs_reboot} = 1;
	}
	my @errors;
	foreach my $field (@TARGET_FIELDS) {
		my $patterns = $values->{$field} // [];
		if ( ref($patterns) ne 'ARRAY' ) {
			push( @errors, '"' . $field . '" must be a array' );
			next;
		}
		$compiled{ $TARGET_KEYS{$field} } = eval { compile_patterns( $patterns, $TEXT_FIELDS{$field} ) };
		if ($EVAL_ERROR) {
			push( @errors, strip_error($EVAL_ERROR) );
		}
	} ## end foreach my $field (@TARGET_FIELDS)
	$compiled{vars} = eval { compile_vars( $values->{var_targets} ) };
	if ($EVAL_ERROR) {
		push( @errors, strip_error($EVAL_ERROR) );
	}
	require Monitoring::Sneck::DangerNoodle::Inventory;
	eval { Monitoring::Sneck::DangerNoodle::Inventory::validate_iwheres( $values->{inventory_targets} ) };
	if ($EVAL_ERROR) {
		push( @errors, strip_error($EVAL_ERROR) );
	}

	if ( defined( $errors[0] ) ) {
		die( join( "\n", @errors ) );
	}

	return \%compiled;
} ## end sub compile_targets

=head2 patterns_match

Returns 1 if any of the patterns match any of the names, otherwise 0.
The patterns may be raw or already compiled via L</compile_patterns>. A
empty or undef list of patterns always matches.

The second arg may be a single name or an array ref of names. The third
is the same as for L</validate_patterns>, for when the patterns are raw.

    patterns_match( [ 'web*' ], 'web-01' );                # 1
    patterns_match( [ 'web*' ], [ 'db', 'web-02' ] );      # 1
    patterns_match( [], 'anything' );                      # 1

=cut

sub patterns_match {
	my ( $patterns, $names, $text ) = @_;

	if ( !defined($patterns) || !defined( $patterns->[0] ) ) {
		return 1;
	}

	if ( ref( $patterns->[0] ) ne 'Regexp' ) {
		$patterns = compile_patterns( $patterns, $text );
	}

	if ( ref($names) ne 'ARRAY' ) {
		$names = [$names];
	}

	foreach my $name ( @{$names} ) {
		next if !defined($name);
		foreach my $regex ( @{$patterns} ) {
			return 1 if $name =~ $regex;
		}
	}

	return 0;
} ## end sub patterns_match

=head2 validate_vars

Checks a hash ref of CMDB var names to array refs of patterns, as taken
by C<var_targets>. Names are letters, digits, and underscores, with
dots to reach into nested vars, such as C<snmpd.enable>. Patterns are
matched as text. Dies listing every problem. Undef is fine.

    validate_vars( { ROLE => ['db'], SITE => ['dc*'] } );

=cut

sub validate_vars {
	my ($vars) = @_;

	return if !defined($vars);
	if ( ref($vars) ne 'HASH' ) {
		die('CMDB var targets must be a hash of var names to arrays of patterns');
	}
	my @errors;
	foreach my $name ( sort( keys( %{$vars} ) ) ) {
		if ( $name !~ /\A[A-Za-z0-9_]+(?:\.[A-Za-z0-9_]+)*\z/ ) {
			push( @errors, 'CMDB var name "' . $name . '" is not valid' );
			next;
		}
		if ( ref( $vars->{$name} ) ne 'ARRAY' || !defined( $vars->{$name}[0] ) ) {
			push( @errors, 'CMDB var "' . $name . '" needs a array of patterns' );
			next;
		}
		eval { validate_patterns( $vars->{$name}, 1 ); };
		if ($EVAL_ERROR) {
			push( @errors, 'CMDB var "' . $name . '": ' . strip_error($EVAL_ERROR) );
		}
	} ## end foreach my $name ( sort( keys( %{$vars} ) ) )

	if ( defined( $errors[0] ) ) {
		die( join( "\n", @errors ) );
	}

	return;
} ## end sub validate_vars

=head2 compile_vars

Compiles a hash ref as checked by L</validate_vars> into a hash ref of
var names to compiled patterns, for C<vars> in L</instance_matches>.
Returns undef if it is undef or empty. Dies if it is not valid.

    my $compiled = compile_vars( { ROLE => ['db'] } );

=cut

sub compile_vars {
	my ($vars) = @_;

	validate_vars($vars);
	if ( !defined($vars) || !%{$vars} ) {
		return undef;
	}

	my %compiled;
	foreach my $name ( keys( %{$vars} ) ) {
		$compiled{$name} = compile_patterns( $vars->{$name}, 1 );
	}

	return \%compiled;
} ## end sub compile_vars

=head2 var_values

Returns the values of a CMDB var, for matching. Dots in the name reach
into nested hashes. An array gives each of its plain values, a JSON
boolean gives 1 or 0, and a missing var or a hash gives nothing.

    my @values = var_values( { snmpd => { enable => JSON::true() } }, 'snmpd.enable' );    # (1)

=cut

sub var_values {
	my ( $vars, $name ) = @_;

	my $value = $vars;
	foreach my $part ( split( /\./, $name ) ) {
		if ( ref($value) ne 'HASH' || !exists( $value->{$part} ) ) {
			return ();
		}
		$value = $value->{$part};
	}

	my @values = ($value);
	if ( ref($value) eq 'ARRAY' ) {
		@values = @{$value};
	}
	my @plain;
	foreach my $item (@values) {
		next if !defined($item);
		if ( JSON::is_bool($item) ) {
			if ($item) {
				push( @plain, 1 );
			} else {
				push( @plain, 0 );
			}
		} elsif ( !ref($item) ) {
			push( @plain, $item );
		}
	} ## end foreach my $item (@values)

	return @plain;
} ## end sub var_values

=head2 instance_matches

Checks if an instance matches a set of patterns. Every set given must
match. Group patterns match the primary group or any secondary group,
unless C<primary_only> is true.

The first arg is a hash ref with the keys below, such as from
L</compile_targets>.

- slugs :: Array ref of slug patterns.

- groups :: Array ref of group patterns.

- instances :: Array ref of instance patterns.

- os :: Array ref of OS patterns, such as C<freebsd> or C<linux>.

- os_releases :: Array ref of OS release patterns.

- kernels :: Array ref of kernel version patterns.

- agent_versions :: Optional array ref of agent version patterns. Not a
job target, only a list filter.

- virtualizations :: Optional array ref of patterns matched against both
the virtualization type, C<vm>, C<container>, or C<none>, and what it
runs under, such as C<kvm> or C<jail>, a match on either being enough.
Not a job target, only a list filter.

- hosts :: Optional array ref of patterns matched against the full name
of the instance it runs on, see WHERE THINGS RUN in
L<Monitoring::Sneck::DangerNoodle::Inventory>. Not a job target, only a
list filter.

- vars :: Optional hash ref of CMDB var names to compiled patterns, as
from L</compile_vars>. Every name must match.

- primary_only :: If true, group patterns only check the primary group.

- needs_reboot :: If true, only instances that need a reboot match.

- inventory :: Optional hash ref of the instance IDs C<--iwhere>
filters matched, as from
L<Monitoring::Sneck::DangerNoodle::Inventory/iwhere_ids>. Only those
match.

The second arg is a hash ref with the keys below, as from
L<Monitoring::Sneck::DangerNoodle::Jobs/instances>.

- id :: The instance ID, for C<inventory>.

- slug :: The slug name.

- group :: The primary group name.

- groups :: Array ref of secondary group names.

- instance :: The instance name.

- os, os_release, kernel :: From its inventory, or undef if it has
none. An undef value never matches patterns for it.

- agent_version :: As sent by the agent, or undef. Same as above.

- virtualization_type, virtualization :: From its inventory, or undef.

- runs_on :: The full name of the instance it runs on, or undef.
Same as above.

- reboot_required :: From its inventory, true if it needs a reboot.

- cmdb_vars :: The vars of its CMDB system, or undef if it has none,
which never matches C<vars>.

Returns 1 on a match, otherwise 0.

    my $matched = instance_matches( $compiled, $instance );    # 1

=cut

sub instance_matches {
	my ( $targets, $instance ) = @_;

	return 0 if !patterns_match( $targets->{slugs}, $instance->{slug} );

	my @group_names = ( $instance->{group} );
	if ( !$targets->{primary_only} && defined( $instance->{groups} ) ) {
		push( @group_names, @{ $instance->{groups} } );
	}
	return 0 if !patterns_match( $targets->{groups}, \@group_names );

	return 0 if !patterns_match( $targets->{instances}, $instance->{instance} );

	return 0 if !patterns_match( $targets->{os},             $instance->{os},            1 );
	return 0 if !patterns_match( $targets->{os_releases},    $instance->{os_release},    1 );
	return 0 if !patterns_match( $targets->{kernels},        $instance->{kernel},        1 );
	return 0 if !patterns_match( $targets->{agent_versions}, $instance->{agent_version}, 1 );
	my @virtualization_names = ( $instance->{virtualization_type}, $instance->{virtualization} );
	return 0 if !patterns_match( $targets->{virtualizations}, \@virtualization_names, 1 );
	return 0 if !patterns_match( $targets->{hosts},           $instance->{runs_on},   1 );
	if ( $targets->{needs_reboot} && !$instance->{reboot_required} ) {
		return 0;
	}
	if ( defined( $targets->{inventory} ) && !$targets->{inventory}{ $instance->{id} // '' } ) {
		return 0;
	}

	my $var_targets = $targets->{vars} // {};
	foreach my $name ( keys( %{$var_targets} ) ) {
		my @var_values = var_values( $instance->{cmdb_vars}, $name );
		return 0 if !patterns_match( $var_targets->{$name}, \@var_values, 1 );
	}

	return 1;
} ## end sub instance_matches

1;
