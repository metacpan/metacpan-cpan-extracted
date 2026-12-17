package System::InvAndConf::Test;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use Exporter                  qw(import);
use File::Find                qw();
use File::Slurp               qw(read_file);
use Scalar::Util              qw(blessed);
use Test::Builder             qw();
use System::InvAndConf        qw();
use System::InvAndConf::Area  qw();
use System::InvAndConf::Steps qw();
use System::InvAndConf::Util  qw();

our @EXPORT_OK = qw(
	area_ok part_ok unit_ok plan_ok section_ok report_ok
	area_problems part_problems unit_problems plan_problems section_problems report_problems
	fake_commands
);

=head1 NAME

System::InvAndConf::Test - checking an area, inventory part, config unit, or plan is as System::InvAndConf expects

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Test::More;
    use System::InvAndConf::Test qw(area_ok part_ok unit_ok plan_ok section_ok);

    area_ok('System::InvAndConf::Poudriere');
    part_ok('System::InvAndConf::Poudriere::Inventory::Jails');
    unit_ok('System::InvAndConf::Poudriere::Config');

    System::InvAndConf->register_area('System::InvAndConf::Poudriere');
    section_ok( 'poudriere_jails', System::InvAndConf::Poudriere::Inventory::Jails->collect );

    my $plan = System::InvAndConf::Poudriere::Config->plan( config => $config, facts => $facts, dry_run => 1 );
    plan_ok( $plan, 'the plan for a new jail' );

    done_testing;

=head1 DESCRIPTION

Checks that an area, inventory part, or config unit, from this distro or
another, has the same shape as the rest, and that what a part gives
matches its section. Each C<_ok> function is a test that fails with what
is wrong as diagnostics. Each C<_problems> function returns what is
wrong as a list of strings, empty if nothing, for use outside tests.
L</fake_commands> answers the commands a part or unit runs from a table,
so it can be tested without them.

=head1 FUNCTIONS

=head2 area_ok

Tests that an area's entry point is as L<System::InvAndConf/Extending>
says, by L</area_problems>.

- module :: The area's entry point, such as
C<System::InvAndConf::Poudriere>.

- name :: Optional test name. Default :: C<MODULE is an area>

    area_ok('System::InvAndConf::Poudriere');

=cut

sub area_ok {
	my ( $module, $name ) = @_;

	return _report( [ area_problems($module) ], $name // $module . ' is an area' );
}

=head2 part_ok

Tests that an inventory part's module is as
L<System::InvAndConf::Area/collect_parts> and, for one with backends,
L<System::InvAndConf::Type> say, by L</part_problems>.

- module :: The part's module.

- name :: Optional test name. Default :: C<MODULE is a part>

    part_ok('System::InvAndConf::Poudriere::Inventory::Jails');

=cut

sub part_ok {
	my ( $module, $name ) = @_;

	return _report( [ part_problems($module) ], $name // $module . ' is a part' );
}

=head2 unit_ok

Tests that a config unit's module has what L<System::InvAndConf/Config
units> says, by L</unit_problems>.

- module :: The unit's module.

- name :: Optional test name. Default :: C<MODULE is a config unit>

    unit_ok('System::InvAndConf::Poudriere::Config');

=cut

sub unit_ok {
	my ( $module, $name ) = @_;

	return _report( [ unit_problems($module) ], $name // $module . ' is a config unit' );
}

=head2 plan_ok

Tests that a plan is as L<System::InvAndConf::Steps> says, by
L</plan_problems>.

- plan :: The plan, as a unit's C<plan> returned it.

- name :: Optional test name. Default :: C<the plan is well formed>

    plan_ok( $plan, 'the plan for a new jail' );

=cut

sub plan_ok {
	my ( $plan, $name ) = @_;

	return _report( [ plan_problems($plan) ], $name // 'the plan is well formed' );
}

=head2 section_ok

Tests that rows are what their section says, by L</section_problems>,
so what a part gives is what is declared for it, not found out by what
stores it dropping a field.

- section :: The section's name, such as C<poudriere_jails>. Its area
must be registered.

- rows :: The rows, as its part gave them.

- name :: Optional test name. Default :: C<the rows are as SECTION says>

    section_ok( 'poudriere_jails', System::InvAndConf::Poudriere::Inventory::Jails->collect );

=cut

sub section_ok {
	my ( $section, $rows, $name ) = @_;

	return _report( [ section_problems( $section, $rows ) ], $name // 'the rows are as ' . $section . ' says' );
}

=head2 report_ok

Tests that every section of a report has the rows it says, by
L</report_problems>.

- report :: The report, as L<System::InvAndConf/collect> returned it.

- name :: Optional test name. Default :: C<the report is as its sections say>

    report_ok( System::InvAndConf->collect );

=cut

sub report_ok {
	my ( $report, $name ) = @_;

	return _report( [ report_problems($report) ], $name // 'the report is as its sections say' );
}

=head2 area_problems

Returns what is wrong with an area's entry point. Takes...

- module :: The area's entry point.

The problems looked for...

- It does not load, or L<System::InvAndConf/register_area> dies on it,
such as for a name taken, a section not named for it, or an order that
can not be met. Nothing is registered by this.

- It has no C<collect>, or inherits that of L<System::InvAndConf::Area>
with no C<@PARTS> for it to collect.

- One of its C<@PARTS> has a problem, see L</part_problems>.

- One of its C<%SECTIONS> is not at a path in one of its C<@PARTS>.

- One of its config units has a problem, see L</unit_problems>.

    my @problems = area_problems('System::InvAndConf::Poudriere');
    # ( 'no collect', 'part jails: no collect', 'config unit poudriere: no apply' )

=cut

sub area_problems {
	my ($module) = @_;

	# registered in a copy, so the real list is as it was
	local @System::InvAndConf::AREAS = @System::InvAndConf::AREAS;
	if ( !eval { System::InvAndConf->register_area($module); 1 } ) {
		my $error = $@;
		chomp($error);
		return ( 'it can not be registered, ' . $error );
	}

	my $declared = System::InvAndConf::Area::declaration($module);
	my ( $area, $parts, $sections ) = @{$declared}{qw(area parts sections)};
	my @problems;
	my $collect = $module->can('collect');
	if ( !$collect ) {
		push( @problems, 'no collect' );
	} elsif ( $collect == \&System::InvAndConf::Area::collect && !@{$parts} ) {
		# that one would give an empty tree
		push( @problems, 'no parts, and no collect of its own' );
	}
	# register_area has checked every entry, so part_entry can not die
	foreach my $part ( map { System::InvAndConf::Area::part_entry($_) } @{$parts} ) {
		push( @problems,
			map { 'part ' . join( ', ', @{ $part->{keys} } ) . ': ' . $_ }
				part_problems( @{$part}{qw(module method)} ) );
	}
	# A section reports a part, so its path, after the area, starts with
	# a part's key, late parts included. An area without parts gives its
	# tree itself, so any path of it may be there.
	my %part_keys = map { $_ => 1 }
		map { @{ System::InvAndConf::Area::part_entry($_)->{keys} } } ( @{$parts}, @{ $declared->{late_parts} } );
	foreach my $name ( sort( keys( %{$sections} ) ) ) {
		next if !@{$parts};
		my ( undef, $part_key ) = split( /\./, $sections->{$name}{path} // '' );
		push( @problems, 'section ' . $name . ': ' . $sections->{$name}{path} . ' is not in one of its parts' )
			if !$part_keys{ $part_key // '' };
	}
	foreach my $unit_entry ( @{ $area->{configs} // [] } ) {
		push( @problems,
			map { 'config unit ' . $unit_entry->{key} . ': ' . $_ } unit_problems( $unit_entry->{module} ) );
	}

	return @problems;
} ## end sub area_problems

=head2 part_problems

Returns what is wrong with an inventory part's module. Takes...

- module :: The part's module.

- method :: The method its area calls, as in C<@PARTS>. Default ::
C<collect>

The problems looked for...

- It does not load.

- It lacks the method its area calls, C<collect> unless given.

- It has backends, modules under C<MODULE::backends::>, as
L<System::InvAndConf::Type> picks from, and one does not load, or its
POD's C<Backends> section does not link to each of them, and only
them, so what it runs on is told right.

    my @problems = part_problems('System::InvAndConf::Poudriere::Inventory::Jails');
    # ( 'its POD does not list the backend System::InvAndConf::Poudriere::Inventory::Jails::backends::Linux' )

=cut

sub part_problems {
	my ( $module, $method ) = @_;

	$method //= 'collect';
	my $file = eval { System::InvAndConf::Util::load_module($module) };
	if ( !defined($file) ) {
		my $error = $@;
		$error =~ s/\n.*//s;
		return ( 'it does not load, ' . $error );
	}
	return ( 'no ' . $method ) if !$module->can($method);

	# its backends are the modules in the dir of its name, beside it
	( my $backends_dir = $INC{$file} ) =~ s/\.pm\z/\/backends/;
	return () if !-d $backends_dir;
	my @backends;
	File::Find::find(
		{
			no_chdir => 1,
			wanted   => sub {
				return if !/\.pm\z/;
				( my $name = substr( $File::Find::name, length($backends_dir) + 1 ) ) =~ s/\.pm\z//;
				push( @backends, $module . '::backends::' . join( '::', split( m{/}, $name ) ) );
			},
		},
		$backends_dir
	);

	my @problems;
	foreach my $backend ( sort(@backends) ) {
		if ( !eval { System::InvAndConf::Util::load_module($backend) } ) {
			my $error = $@;
			$error =~ s/\n.*//s;
			push( @problems, 'backend ' . $backend . ' does not load, ' . $error );
			next;
		}
	}

	my ($section) = read_file( $INC{$file} ) =~ /^=head2 Backends\n(.*?)^=(?:head|cut)/ms;
	return ( @problems, 'its POD has no Backends section' ) if !defined($section);
	my %listed  = map { $_ => 1 } $section =~ /L<(\Q$module\E::backends::[\w:]+)>/g;
	my %present = map { $_ => 1 } @backends;
	push( @problems, map { 'its POD does not list the backend ' . $_ } grep { !$listed{$_} } sort(@backends) );
	push( @problems,
		map { 'its POD lists ' . $_ . ', which is not there' } grep { !$present{$_} } sort( keys(%listed) ) );

	return @problems;
} ## end sub part_problems

=head2 unit_problems

Returns what is wrong with a config unit's module. Takes...

- module :: The unit's module.

The problems looked for...

- It does not load.

- It lacks one of C<facts>, C<check_config>, C<plan>, or C<apply>.

- Its C<check_config> does not read the config it is given, as when
written as a function, taking only the config, when it is called as a
method, with the class first.

- Its C<check_config> dies on an empty config, rather than returning
what is wrong with it.

    my @problems = unit_problems('System::InvAndConf::Poudriere::Config');    # ()

=cut

sub unit_problems {
	my ($module) = @_;

	if ( !eval { System::InvAndConf::Util::load_module($module) } ) {
		my $error = $@;
		$error =~ s/\n.*//s;
		return ( 'it does not load, ' . $error );
	}

	my @problems = map { 'no ' . $_ } grep { !$module->can($_) } qw(facts check_config plan apply);
	if ( $module->can('check_config') && !eval { $module->check_config( {} ); 1 } ) {
		push( @problems, 'check_config dies on an empty config' );
	}
	# It is called as a method, so one written as a function, taking only
	# the config, is given the class as its config and checks nothing of
	# it. Given a config that notes when it is read, such a one leaves it
	# unread.
	if ( $module->can('check_config') ) {
		my $read = 0;
		tie( my %config, 'System::InvAndConf::Test::Watched', \$read );
		eval { $module->check_config( \%config ) };
		push( @problems,
			'check_config does not read its config, as if written as a function, but is called as a method' )
			if !$read;
	}

	return @problems;
} ## end sub unit_problems

=head2 plan_problems

Returns what is wrong with a plan. Takes...

- plan :: The plan.

The problems looked for...

- It lacks C<dry_run>, 0 or 1, or one of C<steps>, C<not_run>, or
C<skipped>, array refs.

- A dry run has C<steps>.

- A step is not well formed, see
L<System::InvAndConf::Steps/step_errors>.

- A step C<needs> a group whose steps all come after it, so it is done
before what it needs. A group with no steps is fine, as when a file is
already so.

- A skipped entry lacks C<kind>, C<name>, or C<why>.

    my @problems = plan_problems($plan);
    # ( 'steps 2, restart chronyd: needs servers, which is only in later steps' )

=cut

sub plan_problems {
	my ($plan) = @_;

	return ('it is not a hash ref') if ref($plan) ne 'HASH';
	my @problems;
	push( @problems, 'dry_run is not 0 or 1' ) if ( $plan->{dry_run} // '' ) !~ /\A[01]\z/;
	foreach my $key (qw(steps not_run skipped)) {
		push( @problems, $key . ' is not an array ref' ) if ref( $plan->{$key} ) ne 'ARRAY';
	}
	return @problems                                if defined( $problems[0] );
	push( @problems, 'a dry run with steps to do' ) if $plan->{dry_run} && defined( $plan->{steps}[0] );

	foreach my $list (qw(steps not_run)) {
		# where each group is first, by step number
		my %first;
		my $number = 0;
		foreach my $step ( @{ $plan->{$list} } ) {
			$number++;
			$first{ $step->{group} } //= $number if ref($step) eq 'HASH' && defined( $step->{group} );
		}
		$number = 0;
		foreach my $step ( @{ $plan->{$list} } ) {
			$number++;
			my $label  = $list . ' ' . $number . ', ' . ( ref($step) eq 'HASH' ? $step->{summary} // '?' : '?' );
			my @errors = System::InvAndConf::Steps::step_errors($step);
			push( @problems, map { $label . ': ' . $_ } @errors );
			next if defined( $errors[0] );
			my @needs
				= ref( $step->{needs} ) eq 'ARRAY' ? @{ $step->{needs} } : grep { defined($_) } ( $step->{needs} );
			foreach my $need ( grep { defined( $first{$_} ) && $first{$_} > $number } @needs ) {
				push( @problems, $label . ': needs ' . $need . ', which is only in later steps' );
			}
		} ## end foreach my $step ( @{ $plan->{$list} } )
	} ## end foreach my $list (qw(steps not_run))

	my $number = 0;
	foreach my $skipped ( @{ $plan->{skipped} } ) {
		$number++;
		if ( ref($skipped) ne 'HASH' ) {
			push( @problems, 'skipped ' . $number . ' is not a hash ref' );
			next;
		}
		foreach my $key ( grep { !defined( $skipped->{$_} ) } qw(kind name why) ) {
			push( @problems, 'skipped ' . $number . ' has no ' . $key );
		}
	} ## end foreach my $skipped ( @{ $plan->{skipped} } )

	return @problems;
} ## end sub plan_problems

=head2 section_problems

Returns what is wrong with the rows of a section, see
L<System::InvAndConf/Sections>, each problem once however many rows
have it. Takes...

- section :: The section's name.

- rows :: The rows, an array ref of hash refs, or a hash ref.

The problems looked for...

- The section is not one of an area registered.

- The rows are not an array of hashes, or one hash, the one row.

- There is more than one for a section that is C<single> or has an
empty C<key>.

- A row has something that is not one of its C<fields>, nor named in
its C<unreported>. C<raw> may always be there, as may what another
section's C<path> is under this one's, such as C<hosts> in the hash of
C<network.resolver>. Not checked for a section without C<fields>.

- A field holds an array or a hash its type can not: any may for a
C<hash> or C<json>, and an array of strings and numbers for a C<list>,
C<list_exact>, or, to be joined by commas, a C<str>, C<text>, or
C<text_empty>.

    my @problems = section_problems( 'services', [ { name => 'nginx', runing => 1, vars => 'a' } ] );
    # ( 'runing is not one of its fields' )

=cut

sub section_problems {
	my ( $section, $rows ) = @_;

	my $sections   = System::InvAndConf->sections;
	my $definition = $sections->{$section};
	return ( $section . ' is not a section of an area registered' ) if !defined($definition);
	my @rows = ref($rows) eq 'ARRAY' ? @{$rows} : ref($rows) eq 'HASH' ? ($rows) : ();
	return ('the rows are not an array or a hash') if !ref($rows) || ( ref($rows) ne 'ARRAY' && ref($rows) ne 'HASH' );

	my %problems;
	my $one_row = $definition->{single} || ( ref( $definition->{key} ) eq 'ARRAY' && !@{ $definition->{key} } );
	$problems{ 'there are ' . scalar(@rows) . ' rows, but it only ever has one' } = 1 if $one_row && @rows > 1;

	# What a row may have besides its fields: raw, what it says is not
	# reported, and the next step of the path of a section under it.
	my %allowed = map { $_ => 1 } ( 'raw', @{ $definition->{unreported} // [] } );
	my $path    = $definition->{path} // '';
	foreach my $other ( values( %{$sections} ) ) {
		next if index( $other->{path} // '', $path . '.' ) != 0;
		my ($next_step) = split( /\./, substr( $other->{path}, length($path) + 1 ) );
		$allowed{$next_step} = 1;
	}

	my $fields = $definition->{fields};
	foreach my $row (@rows) {
		if ( ref($row) ne 'HASH' ) {
			$problems{'a row is not a hash'} = 1;
			next;
		}
		next if !defined($fields);
		foreach my $field ( keys( %{$row} ) ) {
			my $value = $row->{$field};
			if ( !exists( $fields->{$field} ) ) {
				$problems{ $field . ' is not one of its fields' } = 1 if !$allowed{$field};
				next;
			}
			next if !ref($value);
			my $type = ref( $fields->{$field} ) eq 'HASH' ? $fields->{$field}{type} : $fields->{$field};
			next if $type eq 'hash' || $type eq 'json';
			next if $type eq 'boolean' && blessed($value);
			# "an ip", "an array", but "a boolean", "a hash"
			my $is_a = ( $type =~ /\A[aeiou]/ ? ' is an ' : ' is a ' ) . $type;
			my $held = lc( ref($value) );
			# a list, or text given as one, its items to be joined by commas
			if ( $type !~ /\A(?:list|list_exact|str|text|text_empty)\z/ ) {
				$problems{ $field . $is_a . ' but holds ' . ( $held =~ /\A[aeiou]/ ? 'an ' : 'a ' ) . $held } = 1;
			} elsif ( ref($value) ne 'ARRAY' || grep { ref($_) } @{$value} ) {
				$problems{ $field . $is_a . ' but holds more than a list of strings and numbers' } = 1;
			}
		} ## end foreach my $field ( keys( %{$row} ) )
	} ## end foreach my $row (@rows)

	return sort( keys(%problems) );
} ## end sub section_problems

=head2 report_problems

Returns what is wrong with the sections of a report, each as
L</section_problems> gives it, after the section's name, and for one
inside an OSLVM, after that too. A section whose path is not there, as
it was skipped, not asked for, or failed, is left out, as is C<system>,
which is made from several paths.

- report :: The report, as L<System::InvAndConf/collect> returned it.

    my @problems = report_problems( System::InvAndConf->collect );
    # ( 'services: runing is not one of its fields', 'jail/www services: runing is not one of its fields' )

=cut

sub report_problems {
	my ($report) = @_;

	my $sections = System::InvAndConf->sections;
	# the host's tree, then that of each OSLVM
	my @trees = ( [ '', $report ] );
	push( @trees, map { [ $_ . ' ', $report->{oslvm}{$_} ] } sort( keys( %{ $report->{oslvm} // {} } ) ) );

	my @problems;
	foreach my $tree_entry (@trees) {
		my ( $label, $tree ) = @{$tree_entry};
		foreach my $section ( sort( keys( %{$sections} ) ) ) {
			my $path = $sections->{$section}{path};
			next if $section eq 'system' || !defined($path);
			my $found = System::InvAndConf::Area::found( $tree, $path );
			next if ref($found) ne 'ARRAY' && ref($found) ne 'HASH';
			push( @problems, map { $label . $section . ': ' . $_ } section_problems( $section, $found ) );
		}
	} ## end foreach my $tree_entry (@trees)

	return @problems;
} ## end sub report_problems

=head2 fake_commands

Returns a code ref to put in place of
L<System::InvAndConf::Util/run_command_status>, which answers from a
table of command lines in place of running them. As
L<System::InvAndConf::Util/run_command> calls that, it is faked too.

- commands :: Hash ref of command lines, the command as the code under
test gives it and its args joined by spaces, to answers. An answer is
the output, with an exit of 0, or an array ref of the output and exit.

- ran :: Optional array ref each command line is pushed to as it is run.

- missing :: Optional array ref of the output and exit of a command not
in C<commands>. Default :: C<[ undef, -1 ]>, as if it were not found.

    my @ran;
    local *System::InvAndConf::Util::run_command_status = fake_commands(
        { 'zfs list -H' => "tank\n", 'zpool status' => [ "pool: tank\n", 1 ] },
        ran => \@ran,
    );

=cut

sub fake_commands {
	my ( $commands, %opts ) = @_;

	return sub {
		my $call = join( ' ', @_ );
		push( @{ $opts{ran} }, $call ) if defined( $opts{ran} );
		my $answer = $commands->{$call};
		return @{ $opts{missing} // [ undef, -1 ] } if !defined($answer);
		return @{$answer}                           if ref($answer) eq 'ARRAY';
		return ( $answer, 0 );
	};
} ## end sub fake_commands

# _report
#
# Reports a test of the problems found, passing if there are none, else
# failing with each as a diagnostic.
#
# Args...
#   - problems :: Array ref of the problems, as from plan_problems.
#   - name :: The test name.
#
# Returns 1 if it passed, else 0, as Test::Builder's ok does.
#
# Example...
#   _report( [ plan_problems($plan) ], 'the plan is well formed' );
sub _report {
	my ( $problems, $name ) = @_;

	my $builder = Test::Builder->new;
	local $Test::Builder::Level = $Test::Builder::Level + 1;
	my $passed = $builder->ok( !defined( $problems->[0] ), $name );
	$builder->diag($_) foreach @{$problems};

	return $passed;
} ## end sub _report

# System::InvAndConf::Test::Watched
#
# An empty hash, to tie, that notes when it is read, so unit_problems
# can tell if a check_config reads the config it is given.
#
# Args, of tie...
#   - read :: Ref to a scalar, set to 1 once the hash is read: a key
#     fetched or asked after, its keys listed, or it used as a boolean.
#
# Reads return undef, so it has no keys, and writes are not kept.
#
# Example...
#   tie( my %config, 'System::InvAndConf::Test::Watched', \my $read );
#   my $name = $config{name};    # undef, and $read is now 1
package System::InvAndConf::Test::Watched;    ## no critic (Modules::ProhibitMultiplePackages)

sub TIEHASH {
	my ( $class, $read ) = @_;

	return bless($read);
}

foreach my $reading (qw(FETCH EXISTS FIRSTKEY NEXTKEY SCALAR)) {
	no strict 'refs';
	*{$reading} = sub { ${ $_[0] } = 1; return undef };
}
sub STORE  { return }
sub DELETE { return }
sub CLEAR  { return }

1;
