package System::InvAndConf::Kernel::Inventory::Modules;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Type';
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::Kernel::Inventory::Modules - reading kernel modules, those loaded at boot, and those blacklisted

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The file modules are loaded at boot from on FreeBSD, and on Linux the
# dirs of the files they are loaded at boot from and blacklisted in, both
# NAME.conf with NAME from System::InvAndConf::Util::tool_name.
our $FREEBSD_LOADER      = '/boot/loader.conf';
our $LINUX_LOAD_DIR      = '/etc/modules-load.d';
our $LINUX_BLACKLIST_DIR = '/etc/modprobe.d';

=head1 SYNOPSIS

    use System::InvAndConf::Kernel::Inventory::Modules;

    my $modules = System::InvAndConf::Kernel::Inventory::Modules->collect( names => ['if_wg'] );
    # { loaded => { zfs => { refs => 1, taint => [], path => '/boot/kernel/zfs.ko' }, ... }, builtin => { ... }, in_use => { zfs => 'a filesystem of type zfs is mounted' },
    #   persist_path => '/boot/loader.conf', persist => "...", persisted => { zfs => 1 },
    #   blacklist_path => undef, blacklist => undef, blacklisted => {} }

=head1 DESCRIPTION

Reads which modules are loaded, which are built into the kernel, which
are in use, and the files that load them at boot or blacklist them.

- FreeBSD :: C<kldstat -v>, with module names being the file names
without C<.ko>, such as C<if_wg> or C<zfs>, and those built into the
kernel by the module names it holds. Modules are loaded at boot via
C<NAME_load="YES"> lines in C</boot/loader.conf>, which is edited a
name at a time. There is no blacklisting.

- Linux :: C</proc/modules> and C<modules.builtin> of the running
kernel, with C<-> and C<_> in names taken as the same, as the kernel
does. Modules are loaded at boot from C</etc/modules-load.d/NAME.conf>
and blacklisted in C</etc/modprobe.d/NAME.conf>, both owned whole, NAME
being L<System::InvAndConf::Util/tool_name>. A blacklisted module gets
C<blacklist> and C<install NAME
/bin/false> lines, so it is neither loaded for a device nor on demand.

A module is in use when other modules depend on it, a device is bound
to it, or a filesystem of its type is mounted, which keeps it from
being unloaded or blacklisted without force.

=head2 Backends

- FreeBSD :: L<System::InvAndConf::Kernel::Inventory::Modules::backends::FreeBSD>

- Linux :: L<System::InvAndConf::Kernel::Inventory::Modules::backends::Linux>

=head1 METHODS

=head2 collect

Returns a hash ref of...

- loaded :: Names of the modules loaded to hash refs of C<refs>, how
many hold it, C<taint>, an array ref of the taint flag names it brought in, see
L<System::InvAndConf::Kernel::Inventory::Taint>, or on FreeBSD C<out_of_tree> for one loaded
from outside C</boot/kernel>, and on FreeBSD C<path>, its file.

- builtin :: Names of those built into the kernel.

- in_use :: Names of loaded modules in use to why.

- persist_path, persist :: The file modules are loaded at boot from,
and its contents, undef if it is not there.

- persisted :: Names loaded at boot from it.

- blacklist_path, blacklist :: Linux only, the blacklist file and its
contents, else undef.

- blacklisted :: Names it blacklists.

Takes C<names>, an array ref of names to check are built in where that
can not be listed, on FreeBSD, and the options of
L<System::InvAndConf::Type/backend>.

=head2 inventory

Lists the modules, for an inventory, as C<kernel.modules> of the report.
Returns an array ref, sorted by name, of hash refs of...

- name :: The module.

- loaded, builtin :: 1 or 0. A built in one is loaded.

- persisted :: 1 if loaded at boot via the file managed, else 0.

- blacklisted :: 1 or 0.

- refs :: How many use it, or undef if not loaded.

- taint :: Array ref of the taint flag names it brought in, see
L<System::InvAndConf::Kernel::Inventory::Taint>, empty if none or not
loaded.

Those loaded or built in are listed, plus those in the files managed.
Takes the options of L</collect>.

    my $modules = System::InvAndConf::Kernel::Inventory::Modules->inventory;
    # [ { name => 'wireguard', loaded => 1, builtin => 0, persisted => 1, blacklisted => 0, refs => 0, taint => [] } ]

=cut

sub inventory {
	my ( $class, %opts ) = @_;

	my $modules = $class->collect(%opts);
	my %names;
	foreach my $group (qw(loaded builtin persisted blacklisted)) {
		my $group_modules = $modules->{$group};
		next if !defined($group_modules);
		foreach my $name ( keys( %{$group_modules} ) ) {
			$names{$name} = 1;
		}
	}

	my @items;
	foreach my $name ( sort( keys(%names) ) ) {
		my %item = (
			name        => $name,
			loaded      => 0,
			builtin     => 0,
			persisted   => 0,
			blacklisted => 0,
			refs        => undef,
			taint       => [],
		);
		if ( $modules->{loaded}{$name} ) {
			$item{loaded} = 1;
			$item{refs}   = $modules->{loaded}{$name}{refs};
			$item{taint}  = $modules->{loaded}{$name}{taint} // [];
		}
		if ( $modules->{builtin}{$name} ) {
			$item{loaded}  = 1;
			$item{builtin} = 1;
		}
		foreach my $key (qw(persisted blacklisted)) {
			$item{$key} = 1 if $modules->{$key}{$name};
		}
		push( @items, \%item );
	} ## end foreach my $name ( sort( keys(%names) ) )

	return \@items;
} ## end sub inventory

=head1 FUNCTIONS

=head2 valid_name

Returns 1 if a module name is safe to use, else 0. Letters, digits,
C<_>, and C<->, starting with a letter, digit, or C<_>, at most 64 long.

    valid_name('if_wg');    # 1

=cut

sub valid_name {
	my ($name) = @_;

	return 0 if !defined($name);
	return 0 if ref($name);
	return 1 if $name =~ /\A[A-Za-z0-9_][A-Za-z0-9_\-]{0,63}\z/;
	return 0;
}

=head2 parse_loader

Parses C</boot/loader.conf> contents. Returns a hash ref of the names
with a C<NAME_load="YES"> line, the last line for a name winning.

    parse_loader(qq{zfs_load="YES"\nif_wg_load="NO"\n});    # { zfs => 1 }

=cut

sub parse_loader {
	my ($content) = @_;

	my %loaded;
	foreach my $line ( split( /\n/, $content // '' ) ) {
		my $entry = _loader_line($line);
		next if !defined($entry);
		$loaded{ $entry->{name} } = $entry->{load};
	}
	# the last line for a name wins, so drop the names it left at NO
	foreach my $name ( keys(%loaded) ) {
		if ( !$loaded{$name} ) {
			delete( $loaded{$name} );
		}
	}

	return \%loaded;
} ## end sub parse_loader

=head2 edit_loader

Edits C</boot/loader.conf> contents, leaving lines it is not told about
alone. A name to load has its first C<NAME_load> line replaced by
C<NAME_load="YES">, and any more removed, or one added at the end. A
name to remove has its C<NAME_load> lines removed. Returns the new
contents.

    my $new = edit_loader( $content, load => ['if_wg'], remove => ['cuse'] );

=cut

sub edit_loader {
	my ( $content, %opts ) = @_;

	my %load;
	foreach my $name ( @{ $opts{load} // [] } ) {
		$load{$name} = 1;
	}
	my %remove;
	foreach my $name ( @{ $opts{remove} // [] } ) {
		$remove{$name} = 1;
	}
	my %done;
	my @lines;
	foreach my $line ( split( /\n/, $content // '' ) ) {
		my $entry = _loader_line($line);
		if ( defined($entry) && $load{ $entry->{name} } ) {
			my $name = $entry->{name};
			next if $done{$name};
			$done{$name} = 1;
			push( @lines, $name . '_load="YES"' );
			next;
		}
		if ( defined($entry) && $remove{ $entry->{name} } ) {
			next;
		}
		push( @lines, $line );
	} ## end foreach my $line ( split( /\n/, $content // '' ...))
	foreach my $name ( sort( keys(%load) ) ) {
		next if $done{$name};
		push( @lines, $name . '_load="YES"' );
	}

	return '' if !defined( $lines[0] );
	return join( "\n", @lines ) . "\n";
} ## end sub edit_loader

=head2 parse_list

Parses a modules-load.d file, a name per line, C<#> and C<;> comments.
Returns a hash ref of the names.

    parse_list("wireguard\n# comment\n");    # { wireguard => 1 }

=cut

sub parse_list {
	my ($content) = @_;

	my %names;
	foreach my $line ( split( /\n/, $content // '' ) ) {
		next if $line =~ /\A\s*(?:[#;]|\z)/;
		$line         =~ s/\A\s+//;
		$line         =~ s/\s+\z//;
		$names{$line} = 1;
	}

	return \%names;
} ## end sub parse_list

=head2 owned_list

Returns the contents of the owned modules-load.d file for an array ref
of names, a header then a sorted name per line, or an empty string for
none.

    owned_list( ['wireguard'] );

=cut

sub owned_list {
	my ($names) = @_;

	return '' if !defined($names);
	return '' if !defined( $names->[0] );
	my %unique;
	foreach my $name ( @{$names} ) {
		$unique{$name} = 1;
	}
	my $content = System::InvAndConf::Util::managed_header('#') . "\n";
	foreach my $name ( sort( keys(%unique) ) ) {
		$content .= $name . "\n";
	}

	return $content;
} ## end sub owned_list

=head2 parse_blacklist

Parses a modprobe.d file. Returns a hash ref of the names with a
C<blacklist> line.

    parse_blacklist("blacklist usb_storage\ninstall usb_storage /bin/false\n");    # { usb_storage => 1 }

=cut

sub parse_blacklist {
	my ($content) = @_;

	my %names;
	foreach my $line ( split( /\n/, $content // '' ) ) {
		if ( $line =~ /\A\s*blacklist\s+(\S+)\s*\z/ ) {
			my $name = $1;
			$names{$name} = 1;
		}
	}

	return \%names;
} ## end sub parse_blacklist

=head2 owned_blacklist

Returns the contents of the owned modprobe.d file for an array ref of
names, a header then C<blacklist NAME> and C<install NAME /bin/false>
per name, sorted, or an empty string for none.

    owned_blacklist( ['usb_storage'] );

=cut

sub owned_blacklist {
	my ($names) = @_;

	return '' if !defined($names);
	return '' if !defined( $names->[0] );
	my %unique;
	foreach my $name ( @{$names} ) {
		$unique{$name} = 1;
	}
	my $content = System::InvAndConf::Util::managed_header('#') . "\n";
	foreach my $name ( sort( keys(%unique) ) ) {
		$content .= 'blacklist ' . $name . "\ninstall " . $name . " /bin/false\n";
	}

	return $content;
} ## end sub owned_blacklist

=head2 linux_name

Returns a Linux module name as the kernel lists it, C<-> as C<_>.

    linux_name('nf-conntrack');    # 'nf_conntrack'

=cut

sub linux_name {
	my ($name) = @_;

	my $linux_name = $name;
	$linux_name =~ s/-/_/g;

	return $linux_name;
}

# _loader_line
#
# Parses one loader.conf line, for NAME_load settings.
#
# Args...
#   - line :: The line.
#
# Returns a hash ref, or undef if the line is not a NAME_load setting...
#   - name :: The module name.
#   - load :: 1 if the value is YES, else 0.
#
# Example...
#   _loader_line('zfs_load="YES"');    # { name => 'zfs', load => 1 }
sub _loader_line {
	my ($line) = @_;

	if ( $line =~ /\A\s*([A-Za-z0-9_\-]+)_load\s*=\s*"?([^"#\s]*)"?\s*(?:#.*)?\z/ ) {
		my $name  = $1;
		my $value = $2;
		my $load  = 0;
		if ( lc($value) eq 'yes' ) {
			$load = 1;
		}
		return { name => $name, load => $load };
	}

	return undef;
} ## end sub _loader_line

1;
