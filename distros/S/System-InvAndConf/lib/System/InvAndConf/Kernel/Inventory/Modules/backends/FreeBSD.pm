package System::InvAndConf::Kernel::Inventory::Modules::backends::FreeBSD;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                                                qw(-no_match_vars);
use File::Basename                                                         qw(basename);
use System::InvAndConf::Util                                               qw();
use System::InvAndConf::Kernel::Inventory::Modules                         qw();
use System::InvAndConf::Storage::Inventory::Filesystems::backends::FreeBSD qw();

=head1 NAME

System::InvAndConf::Kernel::Inventory::Modules::backends::FreeBSD - kernel modules on FreeBSD

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    my $modules = System::InvAndConf::Kernel::Inventory::Modules->collect( os => 'freebsd', names => ['if_wg'] );

=head1 DESCRIPTION

Runs C<kldstat -v> for the files loaded and the modules each holds,
with their paths, a file outside C</boot/kernel> being C<out_of_tree>,
C<devinfo> for the drivers devices are attached to, and C<mount -p>, via
libxo JSON, for the filesystem types mounted. A name is a file's name
without C<.ko>, and those the kernel itself holds are built in. A name
asked for that is neither is checked with C<kldstat -q -m>, as a module
can be in a file by another name. C</boot/loader.conf> is read under
C<$System::InvAndConf::Util::ROOT> for tests.

=head1 METHODS

=head2 collect

See L<System::InvAndConf::Kernel::Inventory::Modules/collect>.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $files = parse_kldstat( System::InvAndConf::Util::run_command( 'kldstat', '-v' ) // '' );
	my %loaded;
	my %builtin;
	foreach my $file ( keys( %{$files} ) ) {
		if ( $file eq 'kernel' ) {
			foreach my $module_name ( @{ $files->{$file}{modules} } ) {
				$builtin{$module_name} = 1;
			}
			next;
		}
		my $path = $files->{$file}{path};
		my @taint;
		push( @taint, 'out_of_tree' ) if defined($path) && $path !~ m{\A/boot/kernel/};
		$loaded{$file} = { refs => $files->{$file}{refs}, taint => \@taint, path => $path };
	} ## end foreach my $file ( keys( %{$files} ) )
	foreach my $name ( @{ $opts{names} // [] } ) {
		next if $loaded{$name};
		next if $builtin{$name};
		# a module in the kernel but not one of kldstat's files
		my @status    = System::InvAndConf::Util::run_command_status( 'kldstat', '-q', '-m', $name );
		my $exit_code = $status[1];
		$builtin{$name} = 1 if $exit_code == 0;
	}

	my %in_use;
	foreach my $file ( keys(%loaded) ) {
		$in_use{$file} = 'used by other modules' if $loaded{$file}{refs} > 1;
	}
	my %drivers;
	foreach my $line ( split( /\n/, System::InvAndConf::Util::run_command('devinfo') // '' ) ) {
		# a device such as em0 is driver em, unit 0
		if ( $line =~ /\A\s*([A-Za-z_]+?)[0-9]+\s*\z/ ) {
			my $driver = $1;
			$drivers{$driver} = 1;
		}
	}
	# The first reason found for a module being in use is the one kept.
	foreach my $file ( keys(%loaded) ) {
		my @bound = grep { $drivers{$_} } @{ $files->{$file}{modules} };
		if ( defined( $bound[0] ) && !defined( $in_use{$file} ) ) {
			$in_use{$file} = 'a device is attached to ' . $bound[0];
		}
	}
	my $mounted = System::InvAndConf::Storage::Inventory::Filesystems::backends::FreeBSD::parse_mount_p(
		System::InvAndConf::Util::libxo_json( 'mount', '-p' ) );
	foreach my $type ( map { $_->{fstype} } @{$mounted} ) {
		if ( $loaded{$type} && !defined( $in_use{$type} ) ) {
			$in_use{$type} = 'a filesystem of type ' . $type . ' is mounted';
		}
	}

	my $persist = System::InvAndConf::Util::read_raw($System::InvAndConf::Kernel::Inventory::Modules::FREEBSD_LOADER);

	return {
		loaded         => \%loaded,
		builtin        => \%builtin,
		in_use         => \%in_use,
		persist_path   => $System::InvAndConf::Kernel::Inventory::Modules::FREEBSD_LOADER,
		persist        => $persist,
		persisted      => System::InvAndConf::Kernel::Inventory::Modules::parse_loader($persist),
		blacklist_path => undef,
		blacklist      => undef,
		blacklisted    => {},
	};
} ## end sub collect

=head1 FUNCTIONS

=head2 parse_kldstat

Parses C<kldstat -v> output. Returns a hash ref of file names, without
C<.ko>, to hash refs of C<refs>, C<path>, the file loaded, undef if not shown,
and C<modules>, an array ref of the module names it holds, without any
C<bus/> before them.

    my $files = parse_kldstat($output);
    # { kernel => { refs => 40, path => '/boot/kernel/kernel', modules => [ 'em', ... ] },
    #   zfs => { refs => 1, path => '/boot/kernel/zfs.ko', modules => ['zfsctrl'] } }

=cut

sub parse_kldstat {
	my ($output) = @_;

	my %files;
	my $current;
	foreach my $line ( split( /\n/, $output // '' ) ) {
		if ( $line =~ /\A\s*[0-9]+\s+([0-9]+)\s+0x[0-9a-fA-F]+\s+[0-9a-fA-F]+\s+(\S+)(?:\s+\((\S+)\))?/ ) {
			my $refs = $1;
			my $file = $2;
			my $path = $3;
			$current = $file;
			$current =~ s/\.ko\z//;
			$files{$current} = { refs => 0 + $refs, path => $path, modules => [] };
			next;
		}
		# a module line under the current file, such as '   35 pci/em'
		next if !defined($current);
		if ( $line =~ /\A\s+[0-9]+\s+(\S+)\s*\z/ ) {
			my $module_path = $1;
			my $module_name = basename($module_path);
			push( @{ $files{$current}{modules} }, $module_name );
		}
	} ## end foreach my $line ( split( /\n/, $output // '' ))

	return \%files;
} ## end sub parse_kldstat

1;
