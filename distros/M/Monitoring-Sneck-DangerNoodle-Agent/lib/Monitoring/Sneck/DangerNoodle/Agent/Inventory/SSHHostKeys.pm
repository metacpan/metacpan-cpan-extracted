package Monitoring::Sneck::DangerNoodle::Agent::Inventory::SSHHostKeys;

use 5.020;
no feature 'unicode_strings';
use strict;
use warnings;
use English      qw(-no_match_vars);
use Digest::SHA  qw(sha256);
use MIME::Base64 qw(decode_base64 encode_base64);

=head1 NAME

Monitoring::Sneck::DangerNoodle::Agent::Inventory::SSHHostKeys - the SSH host key fingerprints of the inventory

=head1 VERSION

Version 0.0.1

=cut

our $VERSION = '0.0.1';

=head1 SYNOPSIS

    use Monitoring::Sneck::DangerNoodle::Agent::Inventory::SSHHostKeys;

    Monitoring::Sneck::DangerNoodle::Agent::Inventory::SSHHostKeys::add($report);

=head1 DESCRIPTION

Adds C<ssh_host_keys> to the system section of a report, the SHA256
fingerprints of the public host keys in C</etc/ssh>, as C<ssh-keygen -l>
gives them, such as C<SHA256:nThbg6kXUpJWGl7E1IGOCspRomTxdCARLviKw6E5SY8>,
comma separated and sorted. The server uses them to find cloned
machines, see L<Monitoring::Sneck::DangerNoodle::Inventory/CLONES>.

Only the C<.pub> files are read, never the private keys. With none, or
no C</etc/ssh>, it is left unset.

=head1 FUNCTIONS

=head2 add

Sets C<system.ssh_host_keys> on the report.

Takes C<dir>, the dir holding the C<ssh_host_*_key.pub> files, for
tests. Default :: /etc/ssh

    add($report);
    add( $report, dir => '/tmp/ssh' );

=cut

sub add {
	my ( $report, %opts ) = @_;

	my $dir = $opts{dir} // '/etc/ssh';
	my @fingerprints;
	foreach my $path ( sort( glob( $dir . '/ssh_host_*_key.pub' ) ) ) {
		my $fingerprint = fingerprint($path);
		push( @fingerprints, $fingerprint ) if defined($fingerprint);
	}
	my %unique = map { $_ => 1 } @fingerprints;
	if (%unique) {
		$report->{system}{ssh_host_keys} = join( ',', sort( keys(%unique) ) );
	}

	return;
} ## end sub add

=head2 fingerprint

Returns the SHA256 fingerprint of a OpenSSH public key file, as
C<SHA256:> and the unpadded base64 of the SHA256 of the key blob, the
same as C<ssh-keygen -l -f>. Returns undef if it can not be read or holds
no key.

    my $fingerprint = fingerprint('/etc/ssh/ssh_host_ed25519_key.pub');
    # 'SHA256:nThbg6kXUpJWGl7E1IGOCspRomTxdCARLviKw6E5SY8'

=cut

sub fingerprint {
	my ($path) = @_;

	open( my $fh, '<', $path ) or return undef;
	my $line = <$fh>;
	close($fh);
	return undef if !defined($line);
	# type, base64 blob, then an optional comment
	my ( undef, $encoded ) = split( ' ', $line );
	return undef if !defined($encoded) || $encoded !~ /\A[A-Za-z0-9+\/]+={0,2}\z/;
	my $blob = decode_base64($encoded);
	return undef if $blob eq '';

	my $digest = encode_base64( sha256($blob), '' );
	$digest =~ s/=+\z//;

	return 'SHA256:' . $digest;
} ## end sub fingerprint

1;
