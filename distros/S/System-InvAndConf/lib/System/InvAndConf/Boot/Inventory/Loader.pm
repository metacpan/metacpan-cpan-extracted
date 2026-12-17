package System::InvAndConf::Boot::Inventory::Loader;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                                       qw(-no_match_vars);
use System::InvAndConf::Area                      qw();
use System::InvAndConf::Util                      qw();
use System::InvAndConf::Boot::Inventory::Firmware qw();

=head1 NAME

System::InvAndConf::Boot::Inventory::Loader - the boot loader in use and its settings

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# Files that mean GRUB is in use, when the EFI boot entry does not say.
our @GRUB_FILES = qw(/etc/default/grub /boot/grub/grub.cfg /boot/grub2/grub.cfg);

# Where the EFI system partition may be mounted, for systemd-boot,
# without bootctl.
our @ESP_DIRS = qw(/efi /boot/efi /boot);

# The device path nodes an EFI boot entry's path may start with, which is
# how the end of its label is found when there is no tab, as labels may
# have parens of their own, such as "Intel(R)".
our $DEVICE_PATH_NODES
	= qr/(?:HD|CDROM|PciRoot|PcieRoot|Acpi|VenMedia|VenHw|VenMsg|FvFile|Fv|BBS|MAC|Uri|File|USB|Sata|NVMe|MemoryMapped|Offset)/;

=head1 SYNOPSIS

    use System::InvAndConf::Boot::Inventory::Loader;

    my $loader = System::InvAndConf::Boot::Inventory::Loader->collect( firmware => 'uefi' );

=head1 DESCRIPTION

- Linux :: On UEFI, the path of the current EFI boot entry, from
C<efibootmgr -v>, says which, C<shim> or C<grub> for GRUB and
C<systemd-boot> for systemd-boot. Otherwise GRUB if one of
C<@GRUB_FILES> exists, then systemd-boot if C<loader/loader.conf> is on
the EFI system partition.

- FreeBSD :: Always its own loader.

The settings read...

- GRUB :: The C<GRUB_*> variables of C</etc/default/grub> and
C</etc/default/grub.d/*.cfg>, and on RHEL and the like, the C<args> of
C<grubby --info=DEFAULT>, as the boot loader spec entries hold the
kernel args there. The generated C<grub.cfg> is not read.

- systemd-boot :: C<loader/loader.conf> on the EFI system partition,
found via C<bootctl --print-esp-path>, the C<options> of each Type #1
entry of this install, see L</own_entries>, in C<loader/entries> there
and on the extended boot loader partition, C</etc/kernel/cmdline>, and
the C<LoaderConfigTimeout> and C<LoaderEntryDefault> EFI variables,
which win over C<loader.conf>.

- FreeBSD :: C</boot/loader.conf>, C</boot/loader.conf.local>, and
C</boot/loader.conf.d/*.conf>, minus the C<*_load> lines, as those are
kernel modules.

Paths go through L<System::InvAndConf::Util/root_path>, for tests.

=head1 METHODS

=head2 collect

Returns a hash ref of...

- loader :: C<grub>, C<systemd-boot>, C<loader> for FreeBSD's, or undef
if it can not be told.

- settings :: Array ref of hash refs of C<source>, the file or command,
C<name>, and C<value>, in the order read. If a file sets a name more
than once, the last wins.

- raw :: Hash ref of C<boot_current>, the label of the EFI boot entry
booted from, C<boot_path>, its file, and C<boot_order>, an array ref of
labels, all undef or empty on BIOS or without efibootmgr. For
systemd-boot, also C<uki>, an array ref of the unified kernel images it
boots, those in C<EFI/Linux> and the entries with an C<efi> line.

Takes C<os>, as C<$OSNAME>, defaulting to this system's, and
C<firmware>, as from
L<System::InvAndConf::Boot::Inventory::Firmware/collect>, defaulting to
C<boot.firmware.firmware> of C<collected>, the report so far, else
found.

    my $loader = System::InvAndConf::Boot::Inventory::Loader->collect( firmware => 'uefi' );
    # { loader => 'grub', settings => [ { source => '/etc/default/grub', name => 'GRUB_TIMEOUT', value => '5' }, ... ],
    #   raw => { boot_current => 'debian', boot_path => '\EFI\debian\shimx64.efi', boot_order => [ ... ] } }

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $os     = $opts{os} // $OSNAME;
	my %loader = (
		loader   => undef,
		settings => [],
		raw      => { boot_current => undef, boot_path => undef, boot_order => [] },
	);

	my $firmware = $opts{firmware} // System::InvAndConf::Area::found( $opts{collected}, 'boot.firmware.firmware' );
	$firmware //= System::InvAndConf::Boot::Inventory::Firmware->collect(%opts)->{firmware};
	if ( ( $firmware // '' ) eq 'uefi' && defined( System::InvAndConf::Util::find_in_path('efibootmgr') ) ) {
		my $efi = parse_efibootmgr( System::InvAndConf::Util::run_command( 'efibootmgr', '-v' ) );
		my $current;
		$current = $efi->{entries}{ $efi->{current} } if defined( $efi->{current} );
		if ( defined($current) ) {
			$loader{raw}{boot_current} = $current->{label};
			$loader{raw}{boot_path}    = $current->{path};
		}
		foreach my $number ( @{ $efi->{order} } ) {
			my $entry = $efi->{entries}{$number};
			push( @{ $loader{raw}{boot_order} }, defined($entry) ? $entry->{label} : $number );
		}
	} ## end if ( ( $firmware // '' ) eq 'uefi' && defined...)

	if ( $os eq 'freebsd' ) {
		$loader{loader}   = 'loader';
		$loader{settings} = freebsd_settings();
		return \%loader;
	}

	$loader{loader} = loader_from_path( $loader{raw}{boot_path} );
	if ( !defined( $loader{loader} ) ) {
		foreach my $path (@GRUB_FILES) {
			next if !-e System::InvAndConf::Util::root_path($path);
			$loader{loader} = 'grub';
			last;
		}
	}
	if ( !defined( $loader{loader} ) && defined( esp_dir() ) ) {
		$loader{loader} = 'systemd-boot';
	}

	if ( ( $loader{loader} // '' ) eq 'grub' ) {
		$loader{settings} = grub_settings();
	} elsif ( ( $loader{loader} // '' ) eq 'systemd-boot' ) {
		$loader{settings} = systemd_boot_settings();
		my $esp = esp_path();
		if ( defined($esp) ) {
			my @ukis = ( ukis($esp), map { $_->{path} } grep { $_->{uki} } @{ entries($esp) } );
			$loader{raw}{uki} = \@ukis;
		}
	}

	return \%loader;
} ## end sub collect

=head1 FUNCTIONS

=head2 loader_from_path

Returns the boot loader an EFI boot entry's file is for, C<grub> or
C<systemd-boot>, or undef if it can not be told, such as for the
fallback C<\EFI\BOOT\BOOTX64.EFI>.

    loader_from_path('\EFI\debian\shimx64.efi');    # 'grub'

=cut

sub loader_from_path {
	my ($path) = @_;

	return undef          if !defined($path);
	return 'systemd-boot' if $path =~ /systemd/i;
	return 'grub'         if $path =~ /shim|grub/i;

	return undef;
}

=head2 grub_settings

Returns the GRUB settings, as for L</collect>.

    my $settings = grub_settings();

=cut

sub grub_settings {
	my @settings;
	foreach my $path ( '/etc/default/grub', dir_files( '/etc/default/grub.d', '.cfg' ) ) {
		my $variables = parse_shell_vars( System::InvAndConf::Util::read_root($path) );
		foreach my $variable ( @{$variables} ) {
			next if $variable->{name} !~ /\AGRUB_/;
			push( @settings, { source => $path, %{$variable} } );
		}
	}

	if ( defined( System::InvAndConf::Util::find_in_path('grubby') ) ) {
		my $info = parse_shell_vars( System::InvAndConf::Util::run_command( 'grubby', '--info=DEFAULT' ) );
		foreach my $variable ( @{$info} ) {
			next if $variable->{name} ne 'args';
			push( @settings, { source => 'grubby', %{$variable} } );
		}
	}

	return \@settings;
} ## end sub grub_settings

=head2 systemd_boot_settings

Returns the systemd-boot settings, as for L</collect>: those in
C<loader.conf>, the C<options> of each Type #1 entry, with the entry as
the source, only those of this install, see L</own_entries>,
C</etc/kernel/cmdline>, and C<timeout> and C<default> from
the EFI variables set by C<bootctl set-timeout> and C<set-default>, with
C<efivars> as the source, which win over C<loader.conf>.

    my $settings = systemd_boot_settings();

=cut

sub systemd_boot_settings {
	my @settings;

	my $esp = esp_path();
	if ( defined($esp) ) {
		my $path = $esp . '/loader/loader.conf';
		my @loader_settings;
		foreach my $line ( split( /\n/, System::InvAndConf::Util::read_root($path) // '' ) ) {
			next if $line =~ /\A\s*(?:#|\z)/;
			next if $line !~ /\A\s*(\S+)\s*(.*?)\s*\z/;
			push( @loader_settings, { source => $path, name => $1, value => $2 } );
		}
		push( @settings, @{ _last_wins( \@loader_settings ) } );
		foreach my $entry ( @{ own_entries( entries($esp), machine_id() ) } ) {
			push( @settings, { source => $entry->{path}, name => 'options', value => $entry->{options} } );
		}
	} ## end if ( defined($esp) )

	my $cmdline = System::InvAndConf::Util::read_root('/etc/kernel/cmdline');
	if ( defined($cmdline) ) {
		$cmdline =~ s/\s+/ /g;
		$cmdline =~ s/\A | \z//g;
		push( @settings, { source => '/etc/kernel/cmdline', name => 'cmdline', value => $cmdline } );
	}

	my %efi_vars = ( timeout => 'LoaderConfigTimeout', default => 'LoaderEntryDefault' );
	foreach my $name ( sort keys %efi_vars ) {
		my $value = efi_var( $efi_vars{$name} );
		push( @settings, { source => 'efivars', name => $name, value => $value } ) if defined($value);
	}

	return \@settings;
} ## end sub systemd_boot_settings

=head2 freebsd_settings

Returns the FreeBSD loader settings, as for L</collect>.

    my $settings = freebsd_settings();

=cut

sub freebsd_settings {
	my @settings;
	foreach my $path ( '/boot/loader.conf', '/boot/loader.conf.local', dir_files( '/boot/loader.conf.d', '.conf' ) ) {
		my $variables = parse_shell_vars( System::InvAndConf::Util::read_root($path) );
		foreach my $variable ( @{$variables} ) {
			# Kernel modules, reported as those.
			next if $variable->{name} =~ /_load\z/;
			push( @settings, { source => $path, %{$variable} } );
		}
	}

	return \@settings;
} ## end sub freebsd_settings

=head2 esp_dir

Returns where the EFI system partition holding systemd-boot's
C<loader/loader.conf> is mounted, via C<bootctl --print-esp-path>, else
the first of C<@ESP_DIRS> with it, or undef.

    esp_dir();    # '/boot/efi'

=cut

sub esp_dir {
	my @dirs = @ESP_DIRS;
	if ( defined( System::InvAndConf::Util::find_in_path('bootctl') ) ) {
		my $esp = System::InvAndConf::Util::run_command( 'bootctl', '--print-esp-path' );
		if ( defined($esp) ) {
			$esp =~ s/\s+\z//;
			unshift( @dirs, $esp ) if $esp ne '';
		}
	}
	foreach my $dir (@dirs) {
		return $dir if -f System::InvAndConf::Util::root_path( $dir . '/loader/loader.conf' );
	}

	return undef;
} ## end sub esp_dir

=head2 esp_path

Returns where the EFI system partition is mounted, as systemd-boot
uses it, via C<bootctl --print-esp-path>, else the first of
C<@ESP_DIRS> with a C<loader> or C<EFI> dir, or undef. Unlike
L</esp_dir>, a C<loader.conf> need not be there.

    esp_path();    # '/efi'

=cut

sub esp_path {
	if ( defined( System::InvAndConf::Util::find_in_path('bootctl') ) ) {
		my $esp = System::InvAndConf::Util::run_command( 'bootctl', '--print-esp-path' );
		if ( defined($esp) ) {
			$esp =~ s/\s+\z//;
			return $esp if $esp ne '';
		}
	}
	foreach my $dir (@ESP_DIRS) {
		my $real = System::InvAndConf::Util::root_path($dir);
		return $dir if -d $real . '/loader' || -d $real . '/EFI';
	}

	return undef;
} ## end sub esp_path

=head2 entry_dirs

Returns the dirs systemd-boot reads Type #1 entries from, the C<loader/entries>
dir of the EFI system partition and, if there is one, of the extended
boot loader partition, from C<bootctl --print-boot-path>, each once.

Takes the EFI system partition, as from L</esp_path>.

    entry_dirs('/efi');    # ( '/efi/loader/entries', '/boot/loader/entries' )

=cut

sub entry_dirs {
	my ($esp) = @_;

	my @bases = grep { defined } ($esp);
	if ( defined( System::InvAndConf::Util::find_in_path('bootctl') ) ) {
		my $boot = System::InvAndConf::Util::run_command( 'bootctl', '--print-boot-path' );
		if ( defined($boot) ) {
			$boot =~ s/\s+\z//;
			push( @bases, $boot ) if $boot ne '' && !grep { $_ eq $boot } @bases;
		}
	}

	return map { $_ . '/loader/entries' } @bases;
} ## end sub entry_dirs

=head2 entries

Returns an array ref of the Type #1 entries systemd-boot has, hash refs of
C<path>, C<text>, and C<options>, the C<options> lines joined, as from
L</parse_entry>, and C<uki>, 1 if it boots a unified kernel image via an
C<efi> line.

Takes the EFI system partition, as from L</esp_path>.

    my $entries = entries('/efi');

=cut

sub entries {
	my ($esp) = @_;

	my @entries;
	foreach my $dir ( entry_dirs($esp) ) {
		foreach my $path ( dir_files( $dir, '.conf' ) ) {
			my $text = System::InvAndConf::Util::read_raw($path);
			next if !defined($text);
			push( @entries, { path => $path, text => $text, %{ parse_entry($text) } } );
		}
	}

	return \@entries;
} ## end sub entries

=head2 own_entries

Returns the Type #1 entries of this install, those named after its
machine ID or with a C<machine-id> line of it, or all of them if none
are, as other installs may share the EFI system partition. An array ref.

Takes an array ref of entries, hash refs with C<path> and C<text>, and
the machine ID, from C</etc/machine-id>, or undef.

    my $own = own_entries( entries('/efi'), '0123456789abcdef0123456789abcdef' );

=cut

sub own_entries {
	my ( $entries, $machine_id ) = @_;

	return $entries if !defined($machine_id) || $machine_id eq '';
	my @own = grep {
		$_->{path} =~ m{/\Q$machine_id\E[^/]*\z}
			|| ( $_->{text} // '' )
			=~ /^\s*machine-id\s+\Q$machine_id\E\s*$/m
	} @{$entries};

	return @own ? \@own : $entries;
} ## end sub own_entries

=head2 machine_id

Returns the machine ID from C</etc/machine-id>, or undef.

    machine_id();    # '0123456789abcdef0123456789abcdef'

=cut

sub machine_id {
	my $machine_id = System::InvAndConf::Util::read_root('/etc/machine-id');
	return undef if !defined($machine_id);
	$machine_id =~ s/\s+//g;

	return $machine_id eq '' ? undef : $machine_id;
}

=head2 parse_entry

Parses a Type #1 entry into a hash ref of C<options>, its C<options>
lines joined by spaces, and C<uki>, 1 if it has an C<efi> line, which
boots a unified kernel image.

    parse_entry("title Arch\nlinux /vmlinuz-linux\noptions root=UUID=x rw\noptions quiet\n");
    # { options => 'root=UUID=x rw quiet', uki => 0 }

=cut

sub parse_entry {
	my ($text) = @_;

	my @options;
	my $uki = 0;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		next if $line =~ /\A\s*#/;
		if ( $line =~ /\A\s*options\s+(.*?)\s*\z/ ) {
			push( @options, $1 );
		} elsif ( $line =~ /\A\s*efi\s+\S/ ) {
			$uki = 1;
		}
	}

	return { options => join( ' ', @options ), uki => $uki };
} ## end sub parse_entry

=head2 ukis

Returns the unified kernel images systemd-boot finds on its own, those
in C<EFI/Linux> of the EFI system partition and of the extended boot
loader partition, as paths.

Takes the EFI system partition, as from L</esp_path>.

    ukis('/efi');    # ( '/efi/EFI/Linux/arch-linux.efi' )

=cut

sub ukis {
	my ($esp) = @_;

	my @ukis;
	foreach my $dir ( entry_dirs($esp) ) {
		( my $linux_dir = $dir ) =~ s{/loader/entries\z}{/EFI/Linux};
		push( @ukis, dir_files( $linux_dir, '.efi' ) );
	}

	return @ukis;
} ## end sub ukis

=head2 efi_var

Returns the string value of one of systemd-boot's EFI variables, such as
C<LoaderConfigTimeout> or C<LoaderEntryDefault>, set via C<bootctl
set-timeout> and C<set-default>, which win over C<loader.conf>, or undef
if it is not set. The value is UTF-16LE after 4 bytes of attributes.

    efi_var('LoaderConfigTimeout');    # '5'

=cut

sub efi_var {
	my ($name) = @_;

	my $data = System::InvAndConf::Util::read_raw(
		'/sys/firmware/efi/efivars/' . $name . '-4a67b082-0a4c-41cf-b6c7-440b29bb8c4f' );
	return undef if !defined($data) || length($data) < 6;
	my $value = join( '', map { chr($_) } unpack( 'v*', substr( $data, 4 ) ) );
	$value =~ s/\0+\z//;

	return $value eq '' ? undef : $value;
} ## end sub efi_var

=head2 parse_efibootmgr

Parses C<efibootmgr -v>, from Linux or FreeBSD, into a hash ref of
C<current>, the number booted from, C<order>, an array ref of numbers,
and C<entries>, numbers to hash refs of C<label>, C<path>, its
C<File(...)>, or undef, and C<active>, 1 or 0. Numbers are upper case
hex, such as C<0016>.

    parse_efibootmgr("BootCurrent: 0016\nBootOrder: 0016,0017\nBoot0016* debian\tHD(1,GPT,...)/File(\\EFI\\debian\\shimx64.efi)\n");
    # { current => '0016', order => [ '0016', '0017' ],
    #   entries => { '0016' => { label => 'debian', path => '\EFI\debian\shimx64.efi', active => 1 } } }

=cut

sub parse_efibootmgr {
	my ($text) = @_;

	my %efi = ( current => undef, order => [], entries => {} );
	foreach my $line ( split( /\n/, $text // '' ) ) {
		if ( $line =~ /\ABootCurrent\s*:\s*([0-9A-Fa-f]{4})/ ) {
			$efi{current} = uc($1);
		} elsif ( $line =~ /\ABootOrder\s*:\s*(.+?)\s*\z/ ) {
			$efi{order} = [ map { uc($_) } grep { /\A[0-9A-Fa-f]{4}\z/ } split( /[,\s]+/, $1 ) ];
		} elsif ( $line =~ /\A[+\s]?Boot([0-9A-Fa-f]{4})(\*?)\s+(.*?)\s*\z/ ) {
			my ( $number, $active, $rest ) = ( uc($1), $2, $3 );
			my $label = $rest;
			# Linux puts a tab after the label, FreeBSD a space before the
			# device path, such as HD(...).
			if ( $rest =~ /\A(.*?)\t/ ) {
				$label = $1;
			} elsif ( $rest =~ /\A(.*?)\s+$DEVICE_PATH_NODES\(/ ) {
				$label = $1;
			}
			my $path;
			# Not FvFile(...), a firmware volume.
			$path = $1 if $rest =~ /(?<![A-Za-z])File\(([^)]+)\)/;
			$efi{entries}{$number} = { label => $label, path => $path, active => ( $active eq '*' ? 1 : 0 ) };
		} ## end elsif ( $line =~ /\A[+\s]?Boot([0-9A-Fa-f]{4})(\*?)\s+(.*?)\s*\z/)
	} ## end foreach my $line ( split( /\n/, $text // '' ) )

	return \%efi;
} ## end sub parse_efibootmgr

=head2 parse_shell_vars

Parses C<NAME=value> lines, as in C</etc/default/grub>, C<loader.conf>,
and C<grubby --info> output, spaces around the C<=> allowed as
loader.conf does, into an array ref of hash refs of C<name> and
C<value>, with quotes around the value removed, comments skipped, and
the last of a name winning. With C<all> true, every one is kept, in order,
for a value such as C<$X splash> that uses the one before it. Values such as GRUB's backtick commands
are kept as written.

    parse_shell_vars(qq{GRUB_TIMEOUT=5\nGRUB_CMDLINE_LINUX_DEFAULT="quiet"\n});
    # [ { name => 'GRUB_TIMEOUT', value => '5' }, { name => 'GRUB_CMDLINE_LINUX_DEFAULT', value => 'quiet' } ]

=cut

sub parse_shell_vars {
	my ( $text, %opts ) = @_;

	my @variables;
	foreach my $line ( split( /\n/, $text // '' ) ) {
		next if $line =~ /\A\s*#/;
		# loader.conf allows spaces around the =, shell does not, so none are there
		next if $line !~ /\A\s*(?:export\s+)?([A-Za-z_][A-Za-z0-9_.]*)\s*=\s*(.*?)\s*\z/;
		my ( $name, $value ) = ( $1, $2 );
		if ( $value =~ /\A"((?:[^"\\]|\\.)*)"(?:\s*#.*)?\z/ || $value =~ /\A'([^']*)'(?:\s*#.*)?\z/ ) {
			$value = $1;
		} else {
			$value =~ s/\s+#.*\z//;
		}
		push( @variables, { name => $name, value => $value } );
	} ## end foreach my $line ( split( /\n/, $text // '' ) )

	return \@variables if $opts{all};

	return _last_wins( \@variables );
} ## end sub parse_shell_vars

=head2 dir_files

Returns the files in a dir ending in a suffix, sorted, as paths without
C<$System::InvAndConf::Util::ROOT>, or an empty list if it can not be read.

    my @paths = dir_files( '/boot/loader.conf.d', '.conf' );

=cut

sub dir_files {
	my ( $dir, $suffix ) = @_;

	my $real_dir = System::InvAndConf::Util::root_path($dir);
	opendir( my $dir_handle, $real_dir ) or return ();
	my @files = sort( grep { /\Q$suffix\E\z/ && -f $real_dir . '/' . $_ } readdir($dir_handle) );
	closedir($dir_handle);

	return map { $dir . '/' . $_ } @files;
} ## end sub dir_files

# _last_wins
#
# Drops all but the last of items sharing a name, keeping the order the
# last ones were in.
#
# Args...
#   - items :: Array ref of hash refs, each with name.
#
# Returns an array ref of the items kept.
#
# Example...
#   _last_wins( [ { name => 'a', value => 1 }, { name => 'b', value => 2 }, { name => 'a', value => 3 } ] );
#   # [ { name => 'b', value => 2 }, { name => 'a', value => 3 } ]
sub _last_wins {
	my ($items) = @_;

	my %last;
	foreach my $index ( 0 .. $#{$items} ) {
		$last{ $items->[$index]{name} } = $index;
	}

	return [ map { $items->[$_] } grep { $last{ $items->[$_]{name} } == $_ } 0 .. $#{$items} ];
} ## end sub _last_wins

1;
