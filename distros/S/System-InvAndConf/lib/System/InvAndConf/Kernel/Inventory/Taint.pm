package System::InvAndConf::Kernel::Inventory::Taint;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                  qw(-no_match_vars);
use File::Basename           qw(basename dirname);
use File::Slurp              qw(read_file);
use System::InvAndConf::Util qw();

=head1 NAME

System::InvAndConf::Kernel::Inventory::Taint - the kernel's taint flags, decoded, its lockdown mode, and which modules tainted it

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use System::InvAndConf::Kernel::Inventory::Taint;

    my $taint = System::InvAndConf::Kernel::Inventory::Taint->collect;
    # { number => 12288, flags => [ 'out_of_tree', 'unsigned' ], lockdown => 'integrity',
    #   modules => { wireguard => [], zfs => [ 'proprietary', 'out_of_tree' ] } }

    System::InvAndConf::Kernel::Inventory::Taint::decode_number(4097);    # ( 'proprietary', 'out_of_tree' )
    System::InvAndConf::Kernel::Inventory::Taint::decode_letters('OE');   # ( 'out_of_tree', 'unsigned' )

=head1 DESCRIPTION

Linux keeps a bit field of why the kernel is no longer one upstream
would want a bug report about, in C</proc/sys/kernel/tainted>, and each
module's share of it as letters in C</sys/module/NAME/taint>. The
lockdown mode is in C</sys/kernel/security/lockdown>. All are read under
C<$System::InvAndConf::Util::ROOT> for tests.

FreeBSD has no taint flags or lockdown, so it gives undef there, and the
part is skipped. Its nearest equal, a module loaded from outside
C</boot/kernel>, is flagged by
L<System::InvAndConf::Kernel::Inventory::Modules> as C<out_of_tree>.

The flags are named after the kernel's own list...

- proprietary :: C<P>, a module without a GPL compatible license.

- forced_load :: C<F>, a module loaded with C<--force>.

- smp_unsafe :: C<S>, an SMP kernel on a CPU not meant for it.

- forced_unload :: C<R>, a module unloaded with C<--force>.

- machine_check :: C<M>, a machine check exception happened.

- bad_page :: C<B>, a bad page was found.

- user_requested :: C<U>, something in userspace asked for a taint.

- died :: C<D>, the kernel oopsed or hit a BUG.

- acpi_override :: C<A>, an ACPI table was overridden by the user.

- warning :: C<W>, a kernel warning fired.

- staging :: C<C>, a staging driver is loaded.

- firmware_workaround :: C<I>, the kernel worked around a firmware bug.

- out_of_tree :: C<O>, a module not built with the kernel.

- unsigned :: C<E>, an unsigned module was loaded.

- soft_lockup :: C<L>, a soft lockup happened.

- live_patched :: C<K>, the kernel was live patched.

- auxiliary :: C<X>, whatever the distro uses the spare bit for.

- randstruct :: C<T>, built with the structure randomization plugin.

- test :: C<N>, an in-kernel test was run.

=cut

# The taint bits, in bit order, each with the letter the kernel shows it
# as and the name used here.
our @FLAGS = (
	[ 'P', 'proprietary' ],
	[ 'F', 'forced_load' ],
	[ 'S', 'smp_unsafe' ],
	[ 'R', 'forced_unload' ],
	[ 'M', 'machine_check' ],
	[ 'B', 'bad_page' ],
	[ 'U', 'user_requested' ],
	[ 'D', 'died' ],
	[ 'A', 'acpi_override' ],
	[ 'W', 'warning' ],
	[ 'C', 'staging' ],
	[ 'I', 'firmware_workaround' ],
	[ 'O', 'out_of_tree' ],
	[ 'E', 'unsigned' ],
	[ 'L', 'soft_lockup' ],
	[ 'K', 'live_patched' ],
	[ 'X', 'auxiliary' ],
	[ 'T', 'randstruct' ],
	[ 'N', 'test' ],
);

# The files read on Linux.
our $TAINTED_FILE  = '/proc/sys/kernel/tainted';
our $LOCKDOWN_FILE = '/sys/kernel/security/lockdown';
our $MODULES_DIR   = '/sys/module';

=head1 METHODS

=head2 collect

Returns a hash ref of...

- number :: The taint value as a number, or undef where there is none.

- flags :: Array ref of the flag names in it, in bit order, empty for a
clean kernel or no taint value.

- lockdown :: C<none>, C<integrity>, or C<confidentiality>, or undef
where there is no lockdown, or it can not be read.

- modules :: Hash ref of the module names with a taint file to array
refs of their flag names, most empty.

Returns undef on OSes other than Linux, as it is only of Linux. Takes
C<os>, for tests. Default :: the OS this runs on

    my $taint = System::InvAndConf::Kernel::Inventory::Taint->collect;

=cut

sub collect {
	my ( $class, %opts ) = @_;

	return undef if ( $opts{os} // $OSNAME ) ne 'linux';
	my %taint = ( number => undef, flags => [], lockdown => undef, modules => {} );

	my $number = System::InvAndConf::Util::read_raw($TAINTED_FILE);
	if ( defined($number) && $number =~ /\A\s*([0-9]+)\s*\z/ ) {
		$taint{number} = 0 + $1;
		$taint{flags}  = [ decode_number( $taint{number} ) ];
	}

	# the modes with the one in effect in brackets, such as 'none [integrity] confidentiality'
	my $lockdown = System::InvAndConf::Util::read_raw($LOCKDOWN_FILE);
	if ( defined($lockdown) && $lockdown =~ /\[([a-z]+)\]/ ) {
		$taint{lockdown} = $1;
	}

	foreach my $file ( glob( System::InvAndConf::Util::root_path($MODULES_DIR) . '/*/taint' ) ) {
		my $letters = read_file( $file, binmode => ':raw', err_mode => 'quiet' );
		next if !defined($letters);
		$taint{modules}{ basename( dirname($file) ) } = [ decode_letters($letters) ];
	}

	return \%taint;
} ## end sub collect

=head1 FUNCTIONS

=head2 decode_number

Returns the flag names set in a taint number, in bit order. Bits beyond
those known are ignored.

    decode_number(12288);    # ( 'out_of_tree', 'unsigned' )

=cut

sub decode_number {
	my ($number) = @_;

	my @flags;
	return @flags if !defined($number) || $number !~ /\A[0-9]+\z/;
	foreach my $bit ( 0 .. $#FLAGS ) {
		push( @flags, $FLAGS[$bit][1] ) if $number & ( 1 << $bit );
	}

	return @flags;
} ## end sub decode_number

=head2 decode_letters

Returns the flag names for the letters a module's taint file holds, in
bit order, unknown letters ignored.

    decode_letters("OE\n");    # ( 'out_of_tree', 'unsigned' )

=cut

sub decode_letters {
	my ($letters) = @_;

	my @flags;
	return @flags if !defined($letters);
	foreach my $flag (@FLAGS) {
		push( @flags, $flag->[1] ) if index( $letters, $flag->[0] ) >= 0;
	}

	return @flags;
} ## end sub decode_letters

1;
