package System::InvAndConf::CPU::Inventory::CPUs;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                  qw(-no_match_vars);
use System::InvAndConf::Area qw();
use System::InvAndConf::Util qw();
use parent 'System::InvAndConf::Type';

=head1 NAME

System::InvAndConf::CPU::Inventory::CPUs - CPU packages

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::CPU::Inventory::CPUs;

    my $cpus = System::InvAndConf::CPU::Inventory::CPUs->collect;

=head1 DESCRIPTION

Collects an array ref of CPU packages, sockets, as hash refs. Fields
that can not be found are undef.

- package_id :: The package number, from 0.

- vendor :: Such as C<GenuineIntel>, C<AuthenticAMD>, or C<ARM>.

- model :: The model name, such as C<Intel(R) Core(TM) i7-8700 CPU @
3.20GHz>.

- family, model_number, stepping :: As decimal numbers, with the x86
extended family and model folded in.

- cores :: Cores in the package.

- threads :: Hardware threads in the package.

- max_mhz :: The highest clock in MHz.

- microcode :: The microcode revision, as lower case hex without C<0x>,
such as C<f4> or C<a201210>, or undef. Linux has it in C</proc/cpuinfo>,
FreeBSD in MSR C<0x8b> via cpuctl.

- flags :: The CPU's feature flags, lower cased, sorted, and comma
separated, such as C<aes,avx2,sse4_2,vmx>, or undef if not known. Linux
has them in the C<flags> line of C</proc/cpuinfo>, C<Features> on ARM,
FreeBSD in the feature lists of C</var/run/dmesg.boot>, see
L<System::InvAndConf::CPU::Inventory::CPUs::backends::FreeBSD/dmesg_flags>.
The names are each OS's own, so most match, such as C<sse4_2>, C<avx2>,
C<vmx>, and C<svm>, but some do not, such as Linux's C<pni> being
FreeBSD's C<sse3>, and Linux adds ones of its own, such as
C<constant_tsc>.

- raw :: Hash ref of extras, such as C<socket>, the socket designation
from dmidecode, and C<microcode> on Linux, as cpuinfo prints it.

=head2 Backends

- FreeBSD :: L<System::InvAndConf::CPU::Inventory::CPUs::backends::FreeBSD>

- Linux :: L<System::InvAndConf::CPU::Inventory::CPUs::backends::Linux>

=head1 METHODS

=head2 collect

See L<System::InvAndConf::Type/collect>.

=head2 totals

Sums an array ref of CPU packages into a hash ref of C<packages>,
C<cores>, and C<threads>, each undef if zero.

    System::InvAndConf::CPU::Inventory::CPUs->totals($cpus);    # { packages => 1, cores => 6, threads => 12 }

=cut

sub totals {
	my ( $class, $cpus ) = @_;

	my %packages;
	my $cores   = 0;
	my $threads = 0;
	foreach my $cpu ( @{$cpus} ) {
		$packages{ $cpu->{package_id} } = 1;
		$cores   += $cpu->{cores}   // 0;
		$threads += $cpu->{threads} // 0;
	}
	my $package_count = scalar( keys(%packages) );

	# Zero means unknown, so it is returned as undef.
	if ( $package_count == 0 ) {
		$package_count = undef;
	}
	if ( $cores == 0 ) {
		$cores = undef;
	}
	if ( $threads == 0 ) {
		$threads = undef;
	}

	return {
		packages => $package_count,
		cores    => $cores,
		threads  => $threads,
	};
} ## end sub totals

=head2 collect_totals

Returns L</totals> of the CPU packages, as C<cpu.totals> of the report.
Uses C<cpu.packages> of C<collected>, the report so far, if there, else
collects them, taking the options of L</collect>. Returns undef if they
can not be collected.

    my $totals = System::InvAndConf::CPU::Inventory::CPUs->collect_totals( collected => $report );
    # { packages => 1, cores => 6, threads => 12 }

=cut

sub collect_totals {
	my ( $class, %opts ) = @_;

	my $cpus = System::InvAndConf::Area::found( $opts{collected}, 'cpu.packages' ) // $class->collect(%opts);
	return undef if ref($cpus) ne 'ARRAY';

	return $class->totals($cpus);
}

=head1 FUNCTIONS

Shared by the backends.

=head2 flags_text

Turns CPU flag names, separated by spaces or commas, into the form
C<flags> has, lower cased, with C<.> as C<_>,
sorted, unique, and comma separated. Returns undef if given undef or no
names.

- names :: The names, such as C<"fpu vme sse4_2">.

    flags_text('vmx sse4_2 VMX');    # 'sse4_2,vmx'

=cut

sub flags_text {
	my ($names) = @_;

	return undef if !defined($names);
	my %flags;
	foreach my $name ( split( /[\s,]+/, $names ) ) {
		next if $name eq '';
		$name = lc($name);
		$name =~ tr/./_/;
		$flags{$name} = 1;
	}
	return undef if !%flags;

	return join( ',', sort( keys(%flags) ) );
} ## end sub flags_text

=head2 host_flags

Returns the flags of the first CPU, as C<flags> has them, or undef if
they can not be read. For parts other than C<cpu.packages> that go by
them, such as L<System::InvAndConf::CPU::Inventory::Virtualization>.

- os :: As C<$OSNAME>. Default :: C<$OSNAME>

    host_flags( os => 'linux' );    # 'aes,avx2,...,vmx'

=cut

sub host_flags {
	my (%opts) = @_;

	my $os = $opts{os} // $OSNAME;
	if ( $os eq 'linux' ) {
		require System::InvAndConf::CPU::Inventory::CPUs::backends::Linux;
		my $cpuinfo = System::InvAndConf::CPU::Inventory::CPUs::backends::Linux::parse_cpuinfo(
			System::InvAndConf::Util::read_root('/proc/cpuinfo') );
		my ($first) = sort { $a <=> $b } keys( %{$cpuinfo} );
		return undef if !defined($first);
		return flags_text( $cpuinfo->{$first}{flags} // $cpuinfo->{$first}{Features} );
	}
	if ( $os eq 'freebsd' ) {
		require System::InvAndConf::CPU::Inventory::CPUs::backends::FreeBSD;
		return System::InvAndConf::CPU::Inventory::CPUs::backends::FreeBSD::dmesg_flags(
			System::InvAndConf::Util::read_root('/var/run/dmesg.boot') );
	}

	return undef;
} ## end sub host_flags

=head2 microcode_revision

Turns a microcode revision as a kernel or tool prints it, such as
C<0xF4> or C<000000f4>, into lower case hex without C<0x> or leading
zeros. Returns undef if given undef or something that is not hex.

    microcode_revision('0xF4');        # 'f4'
    microcode_revision('00000000');    # '0'

=cut

sub microcode_revision {
	my ($value) = @_;

	return undef if !defined($value);
	return undef if $value !~ /\A\s*(?:0x)?([0-9a-fA-F]+)\s*\z/;
	my $revision = lc($1);
	$revision =~ s/\A0+(?=[0-9a-f])//;

	return $revision;
} ## end sub microcode_revision

1;
