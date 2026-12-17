package Monitoring::Sneck::Checks::freebsd_mca;

use 5.014;
use strict;
use warnings;
use parent 'Monitoring::Sneck::Checks::base';
use Config;

=head1 NAME

Monitoring::Sneck::Checks::freebsd_mca - checks for machine check errors FreeBSD has recorded

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# __sysctl(2), the same number on every FreeBSD arch.
our $SYS_SYSCTL = 202;

# How many of the newest records get a line of their own.
our $SHOWN_RECORDS = 10;

# Bits of the MCi_STATUS of a record, as in x86/specialreg.h.
our $STATUS_ADDRV = 1 << 58;    # mr_addr is valid
our $STATUS_UC    = 1 << 61;    # uncorrected
our $STATUS_OVER  = 1 << 62;    # more errors came before this was read, and were lost

# MCA error codes, the low 16 bits of the status with the filter bit,
# 12, cleared, as [ mask, value, name ]. Others are "other".
our @ERROR_TYPES = (
	[ 0xfff0, 0x0010, 'TLB' ],
	[ 0xff80, 0x0080, 'memory controller' ],
	[ 0xff00, 0x0100, 'cache' ],
	[ 0xf800, 0x0800, 'bus' ],
	[ 0xfc00, 0x0400, 'internal' ],
);

=head1 SYNOPSIS

    mca|perl:freebsd_mca
    mca_ecc_box|perl:freebsd_mca -r -w 10 -c 100

=head1 DESCRIPTION

Reads the machine check records the FreeBSD kernel keeps under
hw.mca.records on amd64, for memory, cache, TLB, bus, and internal CPU
errors. This is the FreeBSD counterpart of
L<Monitoring::Sneck::Checks::edac> and
L<Monitoring::Sneck::Checks::linux_ras>.

- CRITICAL :: Any uncorrected errors. Corrected errors over --critical.

- WARNING :: Corrected errors over --warning. MCA not there or
disabled, with --required.

- UNKNOWN :: Not being FreeBSD, or a record not being readable.

- OK :: Everything else, including MCA not being there, as on arm64,
or disabled, so the same check can go everywhere.

The records are since boot, and include errors the banks still held
from before it, such as the one that caused a machine check panic. If
hw.mca.maxcount is set, only that many of the newest are kept.

The status line counts errors by bank and type, such as "bank 7 memory
controller 3 corrected". The newest ten records follow it, a line each,
with the CPU, and the address when the bank gave one.

=head1 OPTIONS

- -w, --warning :: Range for corrected errors.
Default :: 0

- -c, --critical :: Range for corrected errors.

- -r, --required :: WARNING if MCA is not there or is disabled, for
boxes that should have it.

=cut

sub option_spec { return ( 'warning|w=s', 'critical|c=s', 'required|r' ) }

sub defaults { return { warning => '0' } }

sub ranges { return ( 'warning', 'critical' ) }

=head1 METHODS

=head2 check

Does the check.

=cut

sub check {
	my ($self) = @_;

	die( 'not supported on ' . $self->os . "\n" ) if $self->os ne 'freebsd';

	my $enabled = eval { $self->sysctl('hw.mca.enabled') };
	my $absent  = !defined($enabled) ? 'MCA not supported' : !$enabled ? 'MCA disabled' : undef;
	return $self->finish( $self->opt('required') ? $self->WARNING : $self->OK, $absent ) if defined($absent);

	my $count = $self->sysctl('hw.mca.count');

	my $corrected   = 0;
	my $uncorrected = 0;
	my %by_bank_and_type;    # "bank 7 memory controller" => { corrected => 3, uncorrected => 0 }
	my @record_lines;
	foreach my $index ( 0 .. $count - 1 ) {
		my ( $status, $address, $bank, $cpu ) = $self->record($index);

		my $is_uncorrected = $status & $STATUS_UC;
		my $error_code     = $status & 0xefff;
		my $type           = 'other';
		foreach my $error_type (@ERROR_TYPES) {
			if ( ( $error_code & $error_type->[0] ) == $error_type->[1] ) {
				$type = $error_type->[2];
				last;
			}
		}
		my $kind = $is_uncorrected ? 'uncorrected' : 'corrected';
		if ($is_uncorrected) {
			$uncorrected++;
		} else {
			$corrected++;
		}
		$by_bank_and_type{ 'bank ' . $bank . ' ' . $type }{$kind}++;

		my $line = 'record ' . $index . ', cpu ' . $cpu . ', bank ' . $bank . ', ' . $type . ', ' . $kind;
		$line = $line . sprintf( ', address 0x%x', $address ) if $status & $STATUS_ADDRV;
		$line = $line . ', overflowed'                        if $status & $STATUS_OVER;
		push( @record_lines, $line );
	} ## end foreach my $index ( 0 .. $count - 1 )

	my $code = $self->worst( $self->threshold_status( $corrected, $self->opt('warning'), $self->opt('critical') ),
		$uncorrected ? $self->CRITICAL : $self->OK );
	$self->perfdata(
		label    => 'corrected',
		value    => $corrected,
		warning  => $self->opt('warning'),
		critical => $self->opt('critical'),
		min      => 0,
	);
	$self->perfdata( label => 'uncorrected', value => $uncorrected, critical => 0, min => 0 );

	my $message
		= $count
		. ' record'
		. ( $count == 1 ? '' : 's' ) . ', '
		. $corrected
		. ' corrected, '
		. $uncorrected
		. ' uncorrected';
	foreach my $where ( sort( keys(%by_bank_and_type) ) ) {
		my $counts = $by_bank_and_type{$where};
		$message
			= $message . ', '
			. $where . ' '
			. join( ', ',
				( $counts->{corrected}   ? $counts->{corrected} . ' corrected'     : () ),
				( $counts->{uncorrected} ? $counts->{uncorrected} . ' uncorrected' : () ) );
	}
	splice( @record_lines, 0, -$SHOWN_RECORDS ) if @record_lines > $SHOWN_RECORDS;

	return $self->finish( $code, $message, @record_lines );
} ## end sub check

=head2 record

Reads one machine check record, hw.mca.records.N. sysctl(8) and
L<BSD::Sysctl> can not, as the index is not a named node, so this goes
through __sysctl(2) with the MIB of hw.mca.records and the index on
the end. The MIB is looked up once and kept in the object.

Dies if it can not be read.

- index :: The record, from 0, the oldest, to hw.mca.count - 1.

Returns the parts of struct mca_record from x86/mca.h the check uses,
as integers...

    ( status, address, bank, cpu )

    # a corrected memory controller read error on CPU 3, bank 7
    my @record = $check->record(0);    # ( 0x9c0000000000009f, 0x100002a40, 7, 3 )

=cut

sub record {
	my ( $self, $index ) = @_;

	my $size_t = $Config{sizesize} == 8 ? 'Q' : 'L';

	if ( !defined( $self->{records_mib} ) ) {
		# sysctl.name2oid, { 0, 3 }, takes the name as the new value and gives the MIB as ints
		my $name     = 'hw.mca.records';
		my $name2oid = pack( 'i2', 0, 3 );
		my $mib      = "\0" x 96;
		my $mib_size = pack( $size_t, length($mib) );
		syscall( $SYS_SYSCTL, $name2oid, 2, $mib, $mib_size, $name, length($name) ) == -1
			and die( 'can not look up hw.mca.records, ' . $! . "\n" );
		$self->{records_mib} = [ unpack( 'i*', substr( $mib, 0, unpack( $size_t, $mib_size ) ) ) ];
	} ## end if ( !defined( $self->{records_mib} ) )

	my @mib         = ( @{ $self->{records_mib} }, $index );
	my $packed_mib  = pack( 'i*', @mib );
	my $record      = "\0" x 128;
	my $record_size = pack( $size_t, length($record) );
	syscall( $SYS_SYSCTL, $packed_mib, scalar(@mib), $record, $record_size, 0, 0 ) == -1
		and die( 'can not read hw.mca.records.' . $index . ', ' . $! . "\n" );
	die( 'hw.mca.records.' . $index . ' is too short' . "\n" ) if unpack( $size_t, $record_size ) < 68;

	# mr_status, mr_addr, mr_misc, mr_tsc, mr_apic_id, mr_bank, mr_mcg_cap, mr_mcg_status, mr_cpu_id,
	# mr_cpu_vendor_id, and mr_cpu, which need no padding
	my @fields = unpack( 'Q4 l2 Q2 l3', $record );

	return ( @fields[ 0, 1, 5, 10 ] );
} ## end sub record

1;
