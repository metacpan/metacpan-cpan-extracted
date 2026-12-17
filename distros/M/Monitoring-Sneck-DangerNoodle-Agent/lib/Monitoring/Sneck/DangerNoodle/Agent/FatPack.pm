package Monitoring::Sneck::DangerNoodle::Agent::FatPack;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use Config;
use Cwd            qw(abs_path);
use File::Basename qw(dirname);
use File::Find     qw(find);
use File::Path     qw(make_path);
use File::Spec;
use File::Temp qw(tempdir);
use IPC::Open3 qw(open3);
use Module::CoreList;
use version;

=head1 NAME

Monitoring::Sneck::DangerNoodle::Agent::FatPack - builds a single file agent_dangernoodle

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Monitoring::Sneck::DangerNoodle::Agent::FatPack;

    my $built = Monitoring::Sneck::DangerNoodle::Agent::FatPack::build( output => 'agent_dangernoodle.fat' );
    # { output => 'agent_dangernoodle.fat', bytes => 4380859, packed => 425,
    #   host_needs => [ 'IO::Socket::SSL', 'Net::SSLeay', 'XML::LibXML' ], not_core_at_min => [] }

=head1 DESCRIPTION

Builds a single file agent_dangernoodle holding the agent, System::InvAndConf,
System::Tasks, and every pure Perl module they need that is not part of Perl itself, via
L<App::FatPacker>, from the modules found in C<@INC>. App::FatPacker is only
needed for this, and is loaded when building.

The agent, System::InvAndConf, and System::Tasks are packed whole, as backends
and task types are loaded by name at run time and a trace would miss them. So
are the dirs in C<%ROOT_DIRS> beside a root, such as the agent's own task
types, which live under System::Tasks::Type. Everything else comes from
loading those in a child perl, plus the modules in C<@LAZY_MODULES>, which are
loaded lazily.

Not packed...

- Core modules :: Those in the Perl doing the build. Any not in C<min_perl>
  are returned in C<not_core_at_min>.

- XS modules :: Any non-core module loaded as XS while tracing, along with
  everything under its name space, as the packed Perl half may not match a XS
  half installed on the host. These are returned in C<host_needs>.

- C<@HOST_MODULES> :: Pure Perl, but tied to a XS module in another name
  space, such as IO::Socket::SSL to Net::SSLeay, so the host needs them
  installed. Also returned in C<host_needs>.

- C<@HOST_PROVIDED> :: Parts of a core module's dist, added when it is
  upgraded from CPAN, such as version::vxs. Only the host's own copy of the
  core module loads them, so they are left to it and not reported.

- Mojolicious's optional modules :: Cpanel::JSON::XS, CryptX,
  Future::AsyncAwait, IO::Socket::Socks, and Net::DNS::Native. Used if the
  host has them.

Modules with a pure Perl fallback are traced with the env vars in
C<%RUNTIME_ENV> set, so their XS half is not loaded and they get packed. The
packed script sets the same env vars so the fallbacks are always used.

Mojo::Util reads C<resources/html_entities.txt> from beside itself when
loaded, which a packed module does not have, so the packed copy gets the
file's contents inline instead.

Once built, it is checked twice with only core modules, the packed ones, and
those the host is expected to have, any other module the build host has
failing to load. Once by loading every packed module, and once by running
C<agent_dangernoodle help>.

It can not be built from a fatpacked agent, as its modules are not files.

=cut

# Packed whole, by the module whose dir they live under.
our @ROOT_MODULES = ( 'Monitoring::Sneck::DangerNoodle::Agent', 'System::InvAndConf', 'System::Tasks' );

# Dirs outside a root's own, packed whole from the lib dir it is found in.
our %ROOT_DIRS = ( 'Monitoring::Sneck::DangerNoodle::Agent' => ['System/Tasks/Type'] );

# Under the roots, but only for tests.
our %SKIP_FILES = ( 'System/InvAndConf/Test.pm' => 1 );

# Loaded only via require or Class::Load at run time, so not seen by
# loading the roots.
our @LAZY_MODULES = (
	'App::Cmd::Command::commands', 'App::Cmd::Command::help',
	'App::Cmd::Command::version',  'Getopt::Long::Descriptive',
);

# Module name prefixes the host must have installed, for those not found to
# be XS by tracing. IO::Socket::SSL is tied to Net::SSLeay's version, and
# Net::SSLeay and XML::LibXML are only loaded on some OSes, so the trace may
# not see them.
our @HOST_MODULES = ( 'IO::Socket::SSL', 'Net::SSLeay', 'XML::LibXML' );

# Module name prefixes left to the host's copy of the core module that loads
# them, and not reported as needed.
our @HOST_PROVIDED = ('version');

# Set while tracing and in the packed script, so modules with a pure Perl
# fallback use it.
our %RUNTIME_ENV = (
	PERL_PARAMS_UTIL_PP            => 1,
	PACKAGE_STASH_IMPLEMENTATION   => 'PP',
	CLASS_LOAD_IMPLEMENTATION      => 'PP',
	PARAMS_VALIDATE_IMPLEMENTATION => 'PP',
);

# Only while tracing, keeping Mojolicious from loading its optional XS
# modules, and JSON from loading JSON::XS. The packed script still uses
# them if the host has them.
our %TRACE_ENV = (
	%RUNTIME_ENV,
	PERL_JSON_BACKEND => 'JSON::PP',
	MOJO_NO_ASYNC     => 1,
	MOJO_NO_CRYPTX    => 1,
	MOJO_NO_JSON_XS   => 1,
	MOJO_NO_NNR       => 1,
	MOJO_NO_SOCKS     => 1,
);

our $SHEBANG = '#!/usr/bin/env perl';

# The packed script's own code, after the packed modules.
our $MAIN_CODE = <<'END_MAIN';
use strict;
use warnings;
use Monitoring::Sneck::DangerNoodle::Agent::App;
Monitoring::Sneck::DangerNoodle::Agent::App->run;
END_MAIN

# Run in a child perl, so the builder's own modules do not end up in %INC.
# Requires each file in @ARGV and prints what got loaded, one per line, as
# tab separated...
#     inc, file, path    for each %INC entry
#     xs, module         for each module whose XS half was loaded
our $TRACE_CODE = <<'END_TRACE';
foreach my $file (@ARGV) {
	require $file;
}
foreach my $file ( sort( keys(%INC) ) ) {
	print 'inc' . "\t" . $file . "\t" . ( $INC{$file} // '' ) . "\n";
}
foreach my $module (@DynaLoader::dl_modules) {
	print 'xs' . "\t" . $module . "\n";
}
END_TRACE

# Put first in @INC for the checks. Refuses any module the build host has
# that is not core, not one left to the host, and not found before it in
# @INC, so a module missed by the trace fails the check instead of being
# quietly loaded from the build host. Modules the build host lacks too are
# let through to fail as usual, as System::InvAndConf tries backends that
# may not exist, such as a Linux::Debian one before the Linux one.
# HOST_MODULES_RE is replaced with the prefixes of every module left to the
# host.
our $BLOCKER_CODE = <<'END_BLOCKER';
use Module::CoreList;
BEGIN {
	my $blocker = sub {
		my ( undef, $file ) = @_;
		return if $file !~ /\.pm\z/;
		( my $module = $file ) =~ s{/}{::}g;
		$module =~ s/\.pm\z//;
		return if Module::CoreList::is_core( $module, undef, $] );
		return if $module =~ /\A(?:HOST_MODULES_RE)(?:::|\z)/;
		return if !grep { !ref($_) && -f $_ . '/' . $file } @INC;
		die( 'not packed: ' . $module . "\n" );
	};
	@INC = ( ( defined( $ENV{DN_FATLIB} ) ? ( $ENV{DN_FATLIB} ) : () ), $blocker, @INC );
}
END_BLOCKER

=head1 FUNCTIONS

=head2 build

Builds it, writing it to C<output>, mode 0755. Dies on any error.

- output :: Where to write it. Defaults to C<agent_dangernoodle.fat>.

- include_dirs :: Array ref of dirs to look in for modules before C<@INC>,
  such as C<lib> of a checkout.

- min_perl :: The oldest Perl it should run on, for C<not_core_at_min>,
  dotted, such as C<5.22.0> or C<v5.22>, or decimal, such as C<5.022>.
  C<5.22> is refused, as Perl reads it as 5.220. Defaults to 5.022, as
  Mojolicious needs Sub::Util.

Returns a hash ref of...

- output :: Where it was written.

- bytes :: Its size.

- packed :: How many modules were packed.

- host_needs :: Array ref of the XS modules and C<@HOST_MODULES> prefixes it
  uses, which the host needs installed.

- not_core_at_min :: Array ref of modules left out as core, that are not
  core in C<min_perl>, so a host with that Perl needs them installed.

    my $built = Monitoring::Sneck::DangerNoodle::Agent::FatPack::build(
        output       => '/tmp/agent_dangernoodle',
        include_dirs => [ 'lib', '../System-InvAndConf/lib', '../System-Tasks/lib', '../Crypt-Json-Sign/lib' ],
    );

=cut

sub build {
	my (%opts) = @_;

	my $output   = $opts{output}   // 'agent_dangernoodle.fat';
	my $min_perl = $opts{min_perl} // '5.022';

	# Module::CoreList only knows the decimal form, 5.022000 for 5.22.0, and
	# reads a dotted one as a decimal, 5.22.0 as 5.220, newer than any perl.
	# A decimal with under three places, such as 5.22, is refused, as it is
	# 5.220 to perl but most likely meant as 5.22.0.
	if ( $min_perl =~ /\A(?:v\d+(?:\.\d+)*|\d+\.\d+\.\d+)\z/ ) {
		$min_perl = version->parse($min_perl)->numify;
	} elsif ( $min_perl !~ /\A\d+\.\d{3,}\z/ ) {
		die(      '"'
				. $min_perl
				. '" is not a perl version, use the dotted or decimal form, such as 5.22.0 or 5.022'
				. "\n" );
	}

	# Loaded via a @INC hook, the FatPacked object, instead of from a file.
	if ( ref( $INC{'Monitoring/Sneck/DangerNoodle/Agent/FatPack.pm'} ) ) {
		die( 'can not build from a fatpacked agent, as its modules are not files' . "\n" );
	}
	if ( !eval { require App::FatPacker; 1 } ) {
		die( 'App::FatPacker is needed to build it' . "\n" );
	}

	my @include_dirs;
	foreach my $dir ( @{ $opts{include_dirs} // [] } ) {
		die( $dir . ' not found' . "\n" ) if !-d $dir;
		push( @include_dirs, abs_path($dir) );
	}
	my @search_dirs = ( @include_dirs, grep { !ref($_) } @INC );

	# Every .pm of each root, relative to its lib dir, mapped to its path.
	my %root_files;
	foreach my $root (@ROOT_MODULES) {
		( my $root_file = $root . '.pm' ) =~ s{::}{/}g;
		my ($lib_dir) = grep { -f $_ . '/' . $root_file } @search_dirs;
		if ( !defined($lib_dir) ) {
			die( $root . ' not found, install it or give its lib dir as a include dir' . "\n" );
		}
		$root_files{$root_file} = $lib_dir . '/' . $root_file;
		( my $root_dir = $root_file ) =~ s/\.pm\z//;
		foreach my $dir ( $root_dir, @{ $ROOT_DIRS{$root} // [] } ) {
			next if !-d $lib_dir . '/' . $dir;
			find(
				sub {
					return if !/\.pm\z/ || !-f $_;
					my $relative = File::Spec->abs2rel( $File::Find::name, $lib_dir );
					$root_files{$relative} = $File::Find::name if !$SKIP_FILES{$relative};
				},
				$lib_dir . '/' . $dir
			);
		} ## end foreach my $dir ( $root_dir, @{ $ROOT_DIRS{$root...}})
	} ## end foreach my $root (@ROOT_MODULES)

	# The child gets every search dir, as -I given to this perl is not
	# passed on to it.
	my @lazy_files = map { ( my $file = $_ . '.pm' ) =~ s{::}{/}g; $file } @LAZY_MODULES;
	my $trace_output;
	{
		local @ENV{ keys(%TRACE_ENV) } = values(%TRACE_ENV);
		my $pid = open3(
			my $to_child, my $from_child,
			'>&STDERR',   $^X, ( map { '-I' . $_ } @search_dirs ),
			'-e',         $TRACE_CODE, sort( keys(%root_files) ), @lazy_files
		);
		close($to_child);
		$trace_output = do { local $INPUT_RECORD_SEPARATOR; <$from_child> };
		waitpid( $pid, 0 );
		if ( $CHILD_ERROR != 0 ) {
			die( 'loading the modules to pack failed, see above' . "\n" );
		}
	}

	# Module name to path of each .pm loaded, and the XS modules loaded.
	my %loaded;
	my @xs_loaded;
	foreach my $line ( split( /\n/, $trace_output ) ) {
		my ( $kind, @fields ) = split( /\t/, $line );
		if ( $kind eq 'xs' ) {
			push( @xs_loaded, $fields[0] );
			next;
		}
		next if $fields[0]          !~ /\.pm\z/;
		( my $module = $fields[0] ) =~ s{/}{::}g;
		$module                     =~ s/\.pm\z//;
		$loaded{$module} = $fields[1] // '';
	} ## end foreach my $line ( split( /\n/, $trace_output ))

	my $core_dirs_re = join( '|', map { quotemeta($_) } grep { $_ } @Config{qw(privlibexp archlibexp)} );
	my %core;
	foreach my $module ( keys(%loaded) ) {
		if ( $loaded{$module} =~ /\A(?:$core_dirs_re)\// || Module::CoreList::is_core( $module, undef, $] ) ) {
			$core{$module} = 1;
		}
	}

	# Left to the host and reported, versus left to it quietly. Longest
	# first, so the most specific prefix is the one reported.
	my @host_needs_prefixes = ( @HOST_MODULES, grep { !$core{$_} } @xs_loaded );
	my $host_needs_re    = join( '|', map { quotemeta($_) } sort { length($b) <=> length($a) } @host_needs_prefixes );
	my $host_provided_re = join( '|', map { quotemeta($_) } @HOST_PROVIDED );

	# Sort what was loaded into packed, left to the host, and core.
	my %packed;
	my %host_needs;
	my @not_core_at_min;
	foreach my $module ( sort( keys(%loaded) ) ) {
		( my $file = $module . '.pm' ) =~ s{::}{/}g;

		if ( $root_files{$file} ) {
			$packed{$file} = $root_files{$file};
			next;
		}
		next if $module =~ /\A(?:$host_provided_re)(?:::|\z)/;
		if ( $module =~ /\A($host_needs_re)(?:::|\z)/ ) {
			$host_needs{$1} = 1;
			next;
		}
		if ( $core{$module} ) {
			# Pragmas, being lower case, come with perl, so one newer than
			# min_perl is only loaded on a perl that has it, such as builtin.
			if ( $module !~ /\A[a-z]/ && !Module::CoreList::is_core( $module, undef, $min_perl ) ) {
				push( @not_core_at_min, $module );
			}
			next;
		}
		$packed{$file} = $loaded{$module};
	} ## end foreach my $module ( sort( keys(%loaded) ) )

	# Relative path to contents, for App::FatPacker.
	my %contents;
	foreach my $file ( keys(%packed) ) {
		open( my $module_fh, '<:raw', $packed{$file} )
			or die( 'opening ' . $packed{$file} . ' failed: ' . $OS_ERROR . "\n" );
		$contents{$file} = do { local $INPUT_RECORD_SEPARATOR; <$module_fh> };
		close($module_fh);
	}

	if ( $packed{'Mojo/Util.pm'} ) {
		my $entities_path = dirname( $packed{'Mojo/Util.pm'} ) . '/resources/html_entities.txt';
		open( my $entities_fh, '<:raw', $entities_path )
			or die( 'opening ' . $entities_path . ' failed: ' . $OS_ERROR . "\n" );
		my $entities = do { local $INPUT_RECORD_SEPARATOR; <$entities_fh> };
		close($entities_fh);
		$entities =~ s/\n?\z/\n/;
		$contents{'Mojo/Util.pm'} =~ s{
			^\s*open\ my\ \$file,\ '<',\ \$path\ or\ croak[^\n]*\n
			\s*my\ \$lines\ =\ do\ \{\ local\ \$/;\ <\$file>\ \};[^\n]*\n
		}{  my \$lines = <<'END_FATPACK_HTML_ENTITIES';\n${entities}END_FATPACK_HTML_ENTITIES\n}mx
			or die( 'Mojo::Util no longer reads html_entities.txt the way '
				. __PACKAGE__
				. ' expects, it needs updating'
				. "\n" );
	} ## end if ( $packed{'Mojo/Util.pm'} )

	my $env_code = 'BEGIN { '
		. join( ' ', map { '$ENV{' . $_ . '} = \'' . $RUNTIME_ENV{$_} . '\';' } sort( keys(%RUNTIME_ENV) ) ) . ' }';
	my $packed_script
		= $SHEBANG . "\n" . $env_code . "\n" . App::FatPacker->new->fatpack_code( \%contents ) . "\n" . $MAIN_CODE;

	open( my $output_fh, '>:raw', $output ) or die( 'opening ' . $output . ' failed: ' . $OS_ERROR . "\n" );
	print {$output_fh} $packed_script;
	close($output_fh) or die( 'writing ' . $output . ' failed: ' . $OS_ERROR . "\n" );
	chmod( oct('0755'), $output );

	# Check every packed module loads, and that the script runs, with
	# nothing from the build host but core and the host modules. The first
	# needs the packed modules as files, from %contents so the Mojo::Util
	# change is in them.
	my $host_re = join( '|', $host_needs_re, $host_provided_re );
	( my $blocker_code = $BLOCKER_CODE ) =~ s/HOST_MODULES_RE/$host_re/;
	my $fatlib = tempdir( 'fatpack-XXXXXX', TMPDIR => 1, CLEANUP => 1 );
	foreach my $file ( keys(%contents) ) {
		make_path( dirname( $fatlib . '/' . $file ) );
		open( my $module_fh, '>:raw', $fatlib . '/' . $file )
			or die( 'opening ' . $fatlib . '/' . $file . ' failed: ' . $OS_ERROR . "\n" );
		print {$module_fh} $contents{$file};
		close($module_fh) or die( 'writing ' . $fatlib . '/' . $file . ' failed: ' . $OS_ERROR . "\n" );
	}
	{
		local $ENV{DN_FATLIB} = $fatlib;
		local @ENV{ keys(%RUNTIME_ENV) } = values(%RUNTIME_ENV);
		my $pid = open3(
			my $to_child, my $from_child,
			undef, $^X, '-e',
			$blocker_code . 'require $_ foreach @ARGV;',
			sort( keys(%contents) )
		);
		close($to_child);
		my $check_output = do { local $INPUT_RECORD_SEPARATOR; <$from_child> };
		waitpid( $pid, 0 );
		if ( $CHILD_ERROR != 0 ) {
			die( 'a packed module failed to load with only core and packed modules...' . "\n" . $check_output );
		}
	}
	{
		my $pid = open3(
			my $to_child,      my $from_child,
			undef,             $^X, '-e', $blocker_code . '$0 = shift(@ARGV); do $0; die($@) if $@;',
			abs_path($output), 'help'
		);
		close($to_child);
		my $help_output = do { local $INPUT_RECORD_SEPARATOR; <$from_child> };
		waitpid( $pid, 0 );
		if ( $CHILD_ERROR != 0 ) {
			die( $output . ' help failed...' . "\n" . $help_output );
		}
	}

	return {
		output          => $output,
		bytes           => -s $output,
		packed          => scalar( keys(%packed) ),
		host_needs      => [ sort( keys(%host_needs) ) ],
		not_core_at_min => [ sort(@not_core_at_min) ],
	};
} ## end sub build

1;
