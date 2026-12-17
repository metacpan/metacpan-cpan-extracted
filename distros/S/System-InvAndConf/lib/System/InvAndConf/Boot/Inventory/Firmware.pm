package System::InvAndConf::Boot::Inventory::Firmware;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English                    qw(-no_match_vars);
use System::InvAndConf::Util   qw();
use System::InvAndConf::Sysctl qw();

=head1 NAME

System::InvAndConf::Boot::Inventory::Firmware - UEFI or BIOS, Secure Boot, and the TPM

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

# The EFI variable holding if Secure Boot is on.
our $SECURE_BOOT_VAR = '/sys/firmware/efi/efivars/SecureBoot-8be4df61-93ca-11d2-aa0d-00e098032b8c';

=head1 SYNOPSIS

    use System::InvAndConf::Boot::Inventory::Firmware;

    my $firmware = System::InvAndConf::Boot::Inventory::Firmware->collect;
    # { firmware => 'uefi', secure_boot => 0, tpm => 1, tpm_version => '2.0' }

=head1 DESCRIPTION

- Linux :: UEFI if C</sys/firmware/efi> exists. Secure Boot from the
C<SecureBoot> EFI variable, without needing mokutil. The TPM from
C</sys/class/tpm/tpm0>, its version from C<tpm_version_major>, or on
kernels without it, 1.2 if it has C<caps>, which only 1.2 ones have.

- FreeBSD :: C<machdep.bootmethod>. FreeBSD does not do Secure Boot, so
it is undef on UEFI. The TPM from C</dev/tpm0>, 2.0 if C<tpmtis> or
C<tpmcrb> attached, 1.2 if C<tpm> did.

A TPM turned off in the firmware is not there as far as the OS can see.

Paths go through L<System::InvAndConf::Util/root_path>, for tests.

=head1 METHODS

=head2 collect

Returns a hash ref of...

- firmware :: C<uefi> or C<bios>, or undef if it can not be told.

- secure_boot :: 1 if on, 0 if off or BIOS, or undef if it can not be
told.

- tpm :: 1 if there is a TPM, else 0.

- tpm_version :: C<1.2> or C<2.0>, or undef.

Takes C<os>, as C<$OSNAME>. Default :: C<$OSNAME>

    my $firmware = System::InvAndConf::Boot::Inventory::Firmware->collect( os => 'freebsd' );

=cut

sub collect {
	my ( $class, %opts ) = @_;

	my $os = $opts{os} // $OSNAME;

	my %firmware = ( firmware => undef, secure_boot => undef, tpm => 0, tpm_version => undef );
	if ( $os eq 'freebsd' ) {
		my $method = lc( System::InvAndConf::Sysctl::sysctl('machdep.bootmethod') // '' );
		$firmware{firmware}    = $method if $method eq 'uefi' || $method eq 'bios';
		$firmware{secure_boot} = 0       if $method eq 'bios';
		if ( -e System::InvAndConf::Util::root_path('/dev/tpm0') ) {
			$firmware{tpm} = 1;
			if (   defined( System::InvAndConf::Sysctl::sysctl('dev.tpmtis.0.%desc') )
				|| defined( System::InvAndConf::Sysctl::sysctl('dev.tpmcrb.0.%desc') ) )
			{
				$firmware{tpm_version} = '2.0';
			} elsif ( defined( System::InvAndConf::Sysctl::sysctl('dev.tpm.0.%desc') ) ) {
				$firmware{tpm_version} = '1.2';
			}
		} ## end if ( -e System::InvAndConf::Util::root_path...)
		return \%firmware;
	} ## end if ( $os eq 'freebsd' )

	if ( -d System::InvAndConf::Util::root_path('/sys/firmware/efi') ) {
		$firmware{firmware} = 'uefi';
		if ( -d System::InvAndConf::Util::root_path('/sys/firmware/efi/efivars') ) {
			my $data = System::InvAndConf::Util::read_raw($SECURE_BOOT_VAR);
			# Without the variable, the firmware has no Secure Boot.
			$firmware{secure_boot} = defined($data) ? secure_boot_value($data) : 0;
		}
	} else {
		$firmware{firmware}    = 'bios';
		$firmware{secure_boot} = 0;
	}

	my $tpm_dir = System::InvAndConf::Util::root_path('/sys/class/tpm/tpm0');
	if ( -d $tpm_dir ) {
		$firmware{tpm} = 1;
		my $major = System::InvAndConf::Util::read_text( $tpm_dir . '/tpm_version_major' ) // '';
		if ( $major eq '2' ) {
			$firmware{tpm_version} = '2.0';
		} elsif ( $major eq '1' || -e $tpm_dir . '/caps' ) {
			$firmware{tpm_version} = '1.2';
		}
	}

	return \%firmware;
} ## end sub collect

=head1 FUNCTIONS

=head2 secure_boot_value

Takes the contents of the C<SecureBoot> EFI variable, four bytes of
attributes then one of data, and returns 1 if on, 0 if off, or undef if
it is too short.

    secure_boot_value("\x06\x00\x00\x00\x01");    # 1

=cut

sub secure_boot_value {
	my ($data) = @_;

	return undef if !defined($data) || length($data) < 5;

	return ord( substr( $data, 4, 1 ) ) ? 1 : 0;
}

1;
