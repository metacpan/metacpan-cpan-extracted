package System::InvAndConf::Kernel::Inventory::Modules::backends::Linux;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                        qw(-no_match_vars);
use POSIX                                          qw();
use File::Basename                                 qw(basename);
use System::InvAndConf::Util                       qw();
use System::InvAndConf::Kernel::Inventory::Modules qw();
use System::InvAndConf::Kernel::Inventory::Taint   qw();

=head1 NAME

System::InvAndConf::Kernel::Inventory::Modules::backends::Linux - kernel modules on Linux

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    my $modules = System::InvAndConf::Kernel::Inventory::Modules->collect( os => 'linux' );

=head1 DESCRIPTION

Reads C</proc/modules>, C</lib/modules/$release/modules.builtin> of the
running kernel, the drivers devices are bound to under C</sys/bus>, and
the filesystem types in C</proc/mounts>, and each module's
C</sys/module/NAME/taint>, all under
C<$System::InvAndConf::Util::ROOT> for tests. Names are as the kernel
lists them, C<-> as C<_>.

=head1 METHODS

=head2 collect

See L<System::InvAndConf::Kernel::Inventory::Modules/collect>. Takes C<release>, the kernel
release, for tests. Default :: the running one

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my %loaded;
	my %in_use;
	foreach my $line ( split( /\n/, System::InvAndConf::Util::read_raw('/proc/modules') // '' ) ) {
		# name, size, use count, users, ...
		my @fields = split( /\s+/, $line );
		my $name   = $fields[0];
		my $refs   = $fields[2];
		my $users  = $fields[3] // '';
		next if !defined($refs);
		next if $refs !~ /\A[0-9]+\z/;
		$loaded{$name} = { refs => 0 + $refs, taint => [] };

		if ( $refs > 0 ) {
			my @users;
			foreach my $user ( split( /,/, $users ) ) {
				next if $user eq '';
				next if $user eq '-';
				push( @users, $user );
			}
			my $why = 'its use count is ' . $refs;
			if ( defined( $users[0] ) ) {
				$why = 'used by ' . join( ', ', @users );
			}
			$in_use{$name} = $why;
		} ## end if ( $refs > 0 )
	} ## end foreach my $line ( split( /\n/, System::InvAndConf::Util::read_raw...))

	foreach my $name ( keys(%loaded) ) {
		my $letters = System::InvAndConf::Util::read_raw(
			$System::InvAndConf::Kernel::Inventory::Taint::MODULES_DIR . '/' . $name . '/taint' );
		$loaded{$name}{taint} = [ System::InvAndConf::Kernel::Inventory::Taint::decode_letters($letters) ];
	}

	my $release = $opts{release};
	if ( !defined($release) ) {
		my @uname = POSIX::uname();
		$release = $uname[2];
	}
	my %builtin;
	my $builtin_list = System::InvAndConf::Util::read_raw( '/lib/modules/' . $release . '/modules.builtin' ) // '';
	foreach my $line ( split( /\n/, $builtin_list ) ) {
		if ( $line =~ m{([^/]+)\.ko\z} ) {
			my $file_name = $1;
			$builtin{ System::InvAndConf::Kernel::Inventory::Modules::linux_name($file_name) } = 1;
		}
	}

	# The first reason found for a module being in use is the one kept.
	foreach my $module ( bound_modules() ) {
		if ( $loaded{$module} && !defined( $in_use{$module} ) ) {
			$in_use{$module} = 'a device is bound to it';
		}
	}
	foreach my $line ( split( /\n/, System::InvAndConf::Util::read_raw('/proc/mounts') // '' ) ) {
		# device, mount point, type, ...
		my @fields = split( /\s+/, $line );
		next if !defined( $fields[2] );
		my $type = System::InvAndConf::Kernel::Inventory::Modules::linux_name( $fields[2] );
		if ( $loaded{$type} && !defined( $in_use{$type} ) ) {
			$in_use{$type} = 'a filesystem of type ' . $type . ' is mounted';
		}
	}

	my $tool_name    = System::InvAndConf::Util::tool_name();
	my $persist_path = $System::InvAndConf::Kernel::Inventory::Modules::LINUX_LOAD_DIR . '/' . $tool_name . '.conf';
	my $blacklist_path
		= $System::InvAndConf::Kernel::Inventory::Modules::LINUX_BLACKLIST_DIR . '/' . $tool_name . '.conf';
	my $persist   = System::InvAndConf::Util::read_raw($persist_path);
	my $blacklist = System::InvAndConf::Util::read_raw($blacklist_path);

	return {
		loaded         => \%loaded,
		builtin        => \%builtin,
		in_use         => \%in_use,
		persist_path   => $persist_path,
		persist        => $persist,
		persisted      => System::InvAndConf::Kernel::Inventory::Modules::parse_list($persist),
		blacklist_path => $blacklist_path,
		blacklist      => $blacklist,
		blacklisted    => System::InvAndConf::Kernel::Inventory::Modules::parse_blacklist($blacklist),
	};
} ## end sub collect

=head1 FUNCTIONS

=head2 bound_modules

Returns the sorted, unique modules of the drivers devices are bound to,
via C</sys/bus/*/devices/*/driver/module>.

    my @modules = bound_modules();    # ( 'ahci', 'e1000e', 'nvme', ... )

=cut

sub bound_modules {
	my %modules;
	foreach my $link ( glob( System::InvAndConf::Util::root_path('/sys/bus/*/devices/*/driver/module') ) ) {
		my $target = readlink($link);
		next if !defined($target);
		my $module_name = basename($target);
		$modules{$module_name} = 1;
	}
	my @sorted = sort( keys(%modules) );

	return @sorted;
} ## end sub bound_modules

1;
