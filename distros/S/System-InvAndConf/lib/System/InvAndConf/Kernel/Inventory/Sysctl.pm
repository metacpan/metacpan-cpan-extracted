package System::InvAndConf::Kernel::Inventory::Sysctl;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English qw(-no_match_vars);
use parent 'System::InvAndConf::Type';
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::Kernel::Inventory::Sysctl - reading sysctls and the file they are kept in across reboots

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::Kernel::Inventory::Sysctl;

    my $sysctls = System::InvAndConf::Kernel::Inventory::Sysctl->collect( names => ['kern.ipc.somaxconn'], globs => ['net.inet.tcp.*'] );
    # { values => { 'kern.ipc.somaxconn' => '4096', ... }, writable => { 'kern.ipc.somaxconn' => 1 },
    #   tunable => {}, conf_path => '/etc/sysctl.conf', conf => "...", persisted => { ... } }

=head1 DESCRIPTION

Reads sysctl values, and the file that sets them at boot.

- FreeBSD :: Via C<sysctl>. The values set at boot are kept in
C<$FREEBSD_CONF>, C</etc/sysctl.conf>, which is edited a name at a time,
leaving the rest alone. Read only boot time tunables are told apart, as
they can only be set in C</boot/loader.conf>.

- Linux :: Via C</proc/sys>. The values set at boot are kept in
C</etc/sysctl.d/zz-NAME.conf>, NAME being
L<System::InvAndConf::Util/tool_name>, which is owned
whole. Its name sorts after the numbered files, and after
C<99-sysctl.conf>, which on many distros is C</etc/sysctl.conf>, so what
it sets wins.

Values are compared and reported with whitespace collapsed to single
spaces, as Linux separates some with tabs.

=cut

# The file values are kept in across reboots on FreeBSD, and the dir of
# the one on Linux, zz-NAME.conf with NAME from
# System::InvAndConf::Util::tool_name.
our $FREEBSD_CONF   = '/etc/sysctl.conf';
our $LINUX_CONF_DIR = '/etc/sysctl.d';

# The hardening and posture sysctls read on every host without being
# asked for, per OS, so what a host's posture is can be seen without
# per host globs. Those a kernel does not have are left out.
our %DEFAULT_NAMES = (
	freebsd => [
		qw(
			kern.securelevel kern.randompid kern.coredump kern.sugid_coredump debug.minidump kern.ipc.shm_allow_removed
			kern.elf64.aslr.enable kern.elf64.aslr.pie_enable kern.elf64.aslr.stack kern.elf64.nxstack
			kern.elf32.aslr.enable kern.elf32.aslr.pie_enable kern.elf32.nxstack
			security.bsd.see_other_uids security.bsd.see_other_gids security.bsd.see_jail_proc
			security.bsd.unprivileged_read_msgbuf security.bsd.unprivileged_proc_debug
			security.bsd.hardlink_check_uid security.bsd.hardlink_check_gid security.bsd.stack_guard_page
			security.bsd.unprivileged_mlock security.bsd.map_at_zero security.bsd.allow_destructive_dtrace
			security.bsd.suser_enabled security.jail.jailed
			net.inet.ip.forwarding net.inet6.ip6.forwarding net.inet.ip.random_id net.inet.ip.redirect
			net.inet6.ip6.redirect net.inet.icmp.drop_redirect net.inet.ip.sourceroute net.inet.ip.accept_sourceroute
			net.inet.tcp.blackhole net.inet.udp.blackhole net.inet.tcp.syncookies
		)
	],
	linux => [
		qw(
			kernel.kptr_restrict kernel.dmesg_restrict kernel.yama.ptrace_scope kernel.unprivileged_bpf_disabled
			kernel.randomize_va_space kernel.sysrq kernel.kexec_load_disabled kernel.modules_disabled
			kernel.perf_event_paranoid kernel.io_uring_disabled kernel.unprivileged_userns_clone
			kernel.core_pattern kernel.panic kernel.panic_on_oops
			fs.protected_hardlinks fs.protected_symlinks fs.protected_fifos fs.protected_regular fs.suid_dumpable
			net.core.bpf_jit_harden vm.mmap_min_addr vm.unprivileged_userfaultfd user.max_user_namespaces
			net.ipv4.ip_forward net.ipv6.conf.all.forwarding net.ipv4.tcp_syncookies
			net.ipv4.conf.all.rp_filter net.ipv4.conf.default.rp_filter
			net.ipv4.conf.all.accept_redirects net.ipv4.conf.all.send_redirects net.ipv4.conf.all.accept_source_route
			net.ipv4.conf.all.log_martians net.ipv6.conf.all.accept_redirects net.ipv6.conf.all.accept_source_route
			net.ipv6.conf.all.accept_ra
		)
	],
);

=head2 Backends

- FreeBSD :: L<System::InvAndConf::Kernel::Inventory::Sysctl::backends::FreeBSD>

- Linux :: L<System::InvAndConf::Kernel::Inventory::Sysctl::backends::Linux>

=head1 METHODS

=head2 collect

Returns a hash ref of...

- values :: Names to their values, for the names given, those matching
the globs, and with C<persisted>, those in the file, leaving out those
that do not exist.

- writable :: Names given that can be set while running.

- tunable :: FreeBSD only. Names given that are read only boot time
tunables.

- conf_path :: The file values are kept in.

- conf :: Its contents, undef if it is not there.

- persisted :: Names in it to their values.

Takes...

- names :: Array ref of names.

- globs :: Array ref of globs, see L</glob_regex>, whose matches are
read too. Default :: none

- persisted :: If true, the names in the file are read too. Default :: 0

- defaults :: If true, the posture sysctls in C<%DEFAULT_NAMES> for the
OS are read too, see L</default_names>. Default :: 0

- the options of L<System::InvAndConf::Type/backend>.

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $backend = $class->backend(%opts);
	my @asked   = @{ $opts{names} // [] };
	my %names;
	foreach my $name (@asked) {
		$names{$name} = 1;
	}
	my $globs = $opts{globs};
	if ( !defined($globs) ) {
		$globs = [];
	}
	if ( defined( $globs->[0] ) ) {
		my @regexes = map { glob_regex($_) } @{$globs};
		foreach my $name ( @{ $backend->all_names } ) {
			foreach my $regex (@regexes) {
				if ( $name =~ $regex ) {
					$names{$name} = 1;
					last;
				}
			}
		}
	} ## end if ( defined( $globs->[0] ) )
	my $conf_path = $backend->conf_path;
	my $conf      = System::InvAndConf::Util::read_raw($conf_path);
	my %persisted;
	my $freebsd = $backend->isa('System::InvAndConf::Kernel::Inventory::Sysctl::backends::FreeBSD');
	foreach my $entry ( parse_conf( $conf, freebsd => $freebsd ) ) {
		$persisted{ $entry->{name} } = $entry->{value};
	}
	if ( $opts{persisted} ) {
		foreach my $name ( keys(%persisted) ) {
			$names{$name} = 1;
		}
	}
	if ( $opts{defaults} ) {
		# the backend is picked by OS, so its name says which list applies
		foreach my $name ( default_names( $backend =~ /::FreeBSD\z/ ? 'freebsd' : 'linux' ) ) {
			$names{$name} = 1;
		}
	}

	return {
		values    => $backend->read_values( [ sort( keys(%names) ) ] ),
		writable  => $backend->writable( \@asked ),
		tunable   => $backend->tunable( \@asked ),
		conf_path => $conf_path,
		conf      => $conf,
		persisted => \%persisted,
	};
} ## end sub collect

=head2 inventory

Lists the sysctls, for an inventory, as C<kernel.sysctls> of the report.
Returns an array ref, sorted by name, of hash refs of C<name>, C<value>,
and C<persisted>, the value kept for the next boot, or undef if it is
not. Those kept for the next boot are listed, plus the posture ones, see
L</default_names>, and those matching C<globs>.

Takes C<globs>, an array ref of globs, see L</glob_regex>, and the
options of L</collect>.

    my $sysctls = System::InvAndConf::Kernel::Inventory::Sysctl->inventory( globs => ['vm.*'] );
    # [ { name => 'vm.swappiness', value => '60', persisted => undef }, ... ]

=cut

sub inventory {
	my ( $class, %opts ) = @_;

	my $sysctl = $class->collect( %opts, names => [], persisted => 1, defaults => 1 );
	my @sysctls;
	foreach my $name ( sort( keys( %{ $sysctl->{values} } ) ) ) {
		push( @sysctls,
			{ name => $name, value => $sysctl->{values}{$name}, persisted => $sysctl->{persisted}{$name} } );
	}

	return \@sysctls;
} ## end sub inventory

=head1 FUNCTIONS

=head2 default_names

Returns the names of the posture sysctls read by default on an OS,
C<freebsd> or C<linux>, the securelevel, ASLR, C<security.bsd.*>, and
forwarding ones on FreeBSD, and the C<kptr_restrict>, C<dmesg_restrict>,
C<fs.protected_*>, ptrace, BPF, user namespace, and forwarding ones on
Linux. They are what checks of a host's hardening need to know, not
recommendations, as a router forwards on purpose.

    my @names = default_names('linux');

=cut

sub default_names {
	my ($os) = @_;

	return @{ $DEFAULT_NAMES{ $os // '' } // [] };
}

=head2 valid_name

Returns 1 if a sysctl name is safe to use, else 0. Letters, digits,
and C<_ . % / -> are allowed, starting with a letter, digit, C<_>, or
C<%>, with no empty parts, at most 256 long. C</> is how Linux names a
part that has a C<.> in it, such as a VLAN interface.

    valid_name('net.ipv4.conf.eth0/100.rp_filter');    # 1

=cut

sub valid_name {
	my ($name) = @_;

	return 0 if !defined($name);
	return 0 if ref($name);
	return 0 if length($name) > 256;
	return 0 if $name !~ /\A[A-Za-z0-9_%][A-Za-z0-9_.%\/\-]*\z/;
	# no empty parts, so no '..', '//', './', '/.', and no trailing '.'
	return 0 if $name =~ /\.\./;
	return 0 if $name =~ /\.\z/;
	return 0 if $name =~ /\/\//;
	return 0 if $name =~ /\.\//;
	return 0 if $name =~ /\/\./;
	return 1;
} ## end sub valid_name

=head2 valid_value

Returns 1 if a value is one that can be set and written to the file,
else 0. A string or number, without newlines, C<#>, C<;>, or other
control characters other than tabs, at most 4096 long.

    valid_value('4096 87380 6291456');    # 1

=cut

sub valid_value {
	my ($value) = @_;

	return 0 if !defined($value);
	return 0 if ref($value);
	return 0 if length($value) > 4096;
	return 0 if $value =~ /[#;\x00-\x08\x0a-\x1f\x7f]/;
	return 1;
}

=head2 normalize_value

Returns a value with leading and trailing whitespace removed and the
rest collapsed to single spaces, for comparing.

    normalize_value("4096\t87380\t6291456\n");    # '4096 87380 6291456'

=cut

sub normalize_value {
	my ($value) = @_;

	return undef if !defined($value);
	$value =~ s/\A\s+//;
	$value =~ s/\s+\z//;
	$value =~ s/\s+/ /g;

	return $value;
} ## end sub normalize_value

=head2 parse_conf

Parses a sysctl.conf, C<name=value> or C<name = value> lines, a leading
C<-> on Linux meaning errors are ignored, and C<#> or C<;> comments.
With C<freebsd> true, a value ends at the first space, as FreeBSD reads
the rest of the line as a comment, where Linux keeps it, such as
C<32768 60999>. Returns a list of hash refs of C<name> and C<value>, in
order.

    my @entries = parse_conf("kern.ipc.somaxconn=4096\n# comment\n");
    my @entries = parse_conf( "net.inet.ip.forwarding=1 # router\n", freebsd => 1 );    # value 1

=cut

sub parse_conf {
	my ( $content, %opts ) = @_;

	my @entries;
	foreach my $line ( split( /\n/, $content // '' ) ) {
		my $entry = _conf_line($line);
		next                          if !defined($entry);
		$entry->{value} =~ s/\s.*\z// if $opts{freebsd};
		push( @entries, $entry );
	}

	return @entries;
} ## end sub parse_conf

=head2 edit_conf

Edits a FreeBSD style sysctl.conf, leaving lines it is not told about
alone. A name to set has its first line replaced by C<name=value>, and
any more removed, or is added at the end if it has none. A name wanted
absent has its lines removed. Returns the new contents.

- content :: The current contents, undef for none.

- set :: Hash ref of names to values.

- absent :: Array ref of names.

    my $new = edit_conf( $content, set => { 'kern.ipc.somaxconn' => 4096 }, absent => ['vm.swappiness'] );

=cut

sub edit_conf {
	my ( $content, %opts ) = @_;

	my %set = %{ $opts{set} // {} };
	my %absent;
	foreach my $name ( @{ $opts{absent} // [] } ) {
		$absent{$name} = 1;
	}
	my %done;
	my @lines;
	foreach my $line ( split( /\n/, $content // '' ) ) {
		my $entry = _conf_line($line);
		if ( defined($entry) && exists( $set{ $entry->{name} } ) ) {
			my $name = $entry->{name};
			next if $done{$name};
			$done{$name} = 1;
			push( @lines, $name . '=' . $set{$name} );
			next;
		}
		if ( defined($entry) && $absent{ $entry->{name} } ) {
			next;
		}
		push( @lines, $line );
	} ## end foreach my $line ( split( /\n/, $content // '' ...))
	foreach my $name ( sort( keys(%set) ) ) {
		next if $done{$name};
		push( @lines, $name . '=' . $set{$name} );
	}

	return '' if !defined( $lines[0] );
	return join( "\n", @lines ) . "\n";
} ## end sub edit_conf

=head2 owned_conf

Returns the contents of a Linux sysctl.d file owned whole, a header
then a sorted C<name = value> line per name, or an empty string if there
are none.

    my $content = owned_conf( { 'vm.swappiness' => 10 } );

=cut

sub owned_conf {
	my ($set) = @_;

	return '' if !defined($set);
	return '' if !%{$set};
	my $content = System::InvAndConf::Util::managed_header('#') . "\n";
	foreach my $name ( sort( keys( %{$set} ) ) ) {
		$content .= $name . ' = ' . $set->{$name} . "\n";
	}

	return $content;
} ## end sub owned_conf

=head2 glob_regex

Returns a regex for a sysctl glob. C<*> matches within a part,
C<**> any number of parts, and C<?> one character other than C<.>.

    'net.inet.tcp.sendspace' =~ glob_regex('net.inet.*.sendspace');    # true

=cut

sub glob_regex {
	my ($glob) = @_;

	my $regex = '';
	foreach my $piece ( split( /(\*\*|\*|\?)/, $glob // '' ) ) {
		if ( $piece eq '**' ) {
			$regex .= '.*';
		} elsif ( $piece eq '*' ) {
			$regex .= '[^.]*';
		} elsif ( $piece eq '?' ) {
			$regex .= '[^.]';
		} else {
			$regex .= quotemeta($piece);
		}
	} ## end foreach my $piece ( split( /(\*\*|\*|\?)/, $glob...))

	return qr/\A$regex\z/;
} ## end sub glob_regex

# _conf_line
#
# Parses one sysctl.conf line.
#
# Args...
#   - line :: The line.
#
# Returns a hash ref of name and value, the value trimmed, or undef for a
# comment, blank, or line that is not a setting.
#
# Example...
#   _conf_line(' -net.ipv4.ip_forward = 1 ');    # { name => 'net.ipv4.ip_forward', value => '1' }
sub _conf_line {
	my ($line) = @_;

	return undef if $line =~ /\A\s*(?:[#;]|\z)/;
	if ( $line =~ /\A\s*-?([^=\s]+)\s*=\s*(.*?)\s*\z/ ) {
		my $name  = $1;
		my $value = $2;
		return { name => $name, value => $value };
	}

	return undef;
} ## end sub _conf_line

1;
