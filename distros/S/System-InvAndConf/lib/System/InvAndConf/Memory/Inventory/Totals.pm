package System::InvAndConf::Memory::Inventory::Totals;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                    qw(-no_match_vars);
use System::InvAndConf::Util   qw();
use System::InvAndConf::Sysctl qw();

=head1 NAME

System::InvAndConf::Memory::Inventory::Totals - total memory and swap

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::Memory::Inventory::Totals;

    my $totals = System::InvAndConf::Memory::Inventory::Totals->collect;
    # { memory => 17179869184, swap => 2147483648 }

=head1 DESCRIPTION

The memory and swap the kernel has, as C<memory.totals> of the report.
Linux reads C</proc/meminfo> and FreeBSD the C<hw.physmem> and
C<vm.swap_total> sysctls. Which devices are swap is in
C<storage.mounts>, see L<System::InvAndConf::Storage::Inventory::Mounts>.

=head1 METHODS

=head2 collect

Returns a hash ref of...

- memory :: The memory in bytes, or undef if it can not be read.

- swap :: The swap in bytes, 0 without any, or undef if it can
not be read.

Takes C<os>, as C<$OSNAME>, to read as another OS, for tests. Dies if
the OS is not supported.

    my $totals = System::InvAndConf::Memory::Inventory::Totals->collect( os => 'freebsd' );

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $os = $opts{os} // $OSNAME;
	if ( $os eq 'freebsd' ) {
		return {
			memory => System::InvAndConf::Sysctl::sysctl('hw.physmem'),
			swap   => System::InvAndConf::Sysctl::sysctl('vm.swap_total'),
		};
	}
	die( $class . ' is not supported on ' . $os . "\n" ) if $os ne 'linux';

	# /proc/meminfo gives sizes in kB, turned into bytes here
	my %totals  = ( memory => undef, swap => undef );
	my $meminfo = System::InvAndConf::Util::read_root('/proc/meminfo') // '';
	if ( $meminfo =~ /^MemTotal:\s+([0-9]+)\s+kB/m ) {
		my $memory_kb = $1;
		$totals{memory} = $memory_kb * 1024;
	}
	if ( $meminfo =~ /^SwapTotal:\s+([0-9]+)\s+kB/m ) {
		my $swap_kb = $1;
		$totals{swap} = $swap_kb * 1024;
	}

	return \%totals;
} ## end sub collect

1;
