#!/usr/bin/perl
use strict;
use warnings;

use Net::SSH::Perl;
use Net::SSH::Perl::Key;

=head1 NAME

certificate.pl - log in with an SSH certificate

=head1 SYNOPSIS

	% perl certificate.pl user@host key_file [command]

	% perl certificate.pl mango@host.example ~/.ssh/id_ed25519 uptime

=head1 DESCRIPTION

This shows what's in the certificate for a key, logs in with it, and runs a
command. The default command is C<uname -a>.

A certificate is your public key with a signature from another key that the
server trusts. That other key is the certificate authority (CA). The server
has the CA's public key, so it doesn't need yours.

Here's the whole process, from making the keys to cleaning up. It uses new
keys, so it doesn't change the ones that you already have. Run all of these
commands on your own computer. They log in to C<host.example> as C<mango>,
and you need another way to log in there, such as your usual key, to set it
up.

=head2 Make the CA

The CA is an ordinary SSH key:

	% ssh-keygen -t ed25519 -f ~/.ssh/user_ca -C 'my user CA'

Give it a passphrase, and keep F<user_ca> private. Anyone who has it can make
certificates that the server accepts.

=head2 Make a key to log in with

	% ssh-keygen -t ed25519 -f ~/.ssh/cert_test -C 'certificate test'

If you give this one a passphrase too, this program asks for it.

=head2 Sign the key

Sign the public key with the CA's private key. That makes the certificate:

	% ssh-keygen -s ~/.ssh/user_ca -I cert-test -n mango -V +1d ~/.ssh/cert_test.pub

=over 4

=item * C<-s> is the CA's private key.

=item * C<-I> is a name for the certificate. It goes in the server's log.

=item * C<-n> is the username on the server, not the one on your computer.

=item * C<-V> is how long it's good for. C<+1d> is one day from now.

=back

The certificate is in F<~/.ssh/cert_test-cert.pub>. Leave it next to the
private key, because that's where this program looks for it. To see what's in
it:

	% ssh-keygen -L -f ~/.ssh/cert_test-cert.pub

=head2 Tell the server to trust the CA

Add the CA's public key to F<~/.ssh/authorized_keys> on the server, with
C<cert-authority> in front of it:

	% sed 's/^/cert-authority /' ~/.ssh/user_ca.pub | ssh mango@host.example 'cat >> .ssh/authorized_keys'

Then look at the line:

	% ssh mango@host.example grep -n cert-authority .ssh/authorized_keys

It should be on a line by itself, like this:

	7:cert-authority ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAA... my user CA

Don't add F<cert_test.pub>. The server accepts that key only because of its
certificate.

=head2 Log in with the certificate

	% perl certificate.pl mango@host.example ~/.ssh/cert_test
	Certificate: cert-test
	Good for:    mango
	Valid now:   yes
	Linux host.example ...

It tries the key by itself first. The server refuses that, so then it tries
the certificate. To watch it do that, uncomment the C<debug> line in this
program:

	Trying pubkey authentication with key file '/home/me/.ssh/cert_test'
	Trying certificate '/home/me/.ssh/cert_test-cert.pub' with key file '/home/me/.ssh/cert_test'
	Publickey: it's a certificate with key ID 'cert-test' for mango
	Login completed, opening dummy shell channel.

=head2 Prove that it was the certificate

Sign the same key again, but for a different username. That replaces the
certificate:

	% ssh-keygen -s ~/.ssh/user_ca -I wrong-name -n someone-else -V +1d ~/.ssh/cert_test.pub

Now the server refuses both the key and the certificate, and you get
C<Permission denied>. If the server allows passwords, it asks for yours first:

	% perl certificate.pl mango@host.example ~/.ssh/cert_test

To use it again, sign the key for C<mango> as you did before.

=head2 Clean up

On the server, delete the C<cert-authority> line from
F<~/.ssh/authorized_keys>. After that, it doesn't accept any certificate from
this CA.

On your computer, delete F<cert_test>, F<cert_test.pub> and
F<cert_test-cert.pub> from F<~/.ssh>. Delete F<user_ca> and F<user_ca.pub>
too, unless you want to sign more keys.

=head2 Other ways to do it

"USING A CERTIFICATE" in L<Net::SSH::Perl> shows how to use a certificate in
I<ssh-agent> or in some other file, and how to trust a CA for every user on
the server.

=head1 SEE ALSO

These are in the OpenSSH manual:

=over 4

=item * Making keys: L<https://man.openbsd.org/ssh-keygen>

=item * Signing keys to make certificates: L<https://man.openbsd.org/ssh-keygen#CERTIFICATES>

=item * Loading keys and certificates into I<ssh-agent>: L<https://man.openbsd.org/ssh-add>

=item * Trusting a certificate authority (CA) for one user, with C<cert-authority> in F<authorized_keys>: L<https://man.openbsd.org/sshd#AUTHORIZED_KEYS_FILE_FORMAT>

=item * Trusting a CA for every user: L<https://man.openbsd.org/sshd_config#TrustedUserCAKeys>

=back

=head1 SOURCE AVAILABILITY

This is part of the Net::SSH::Perl distribution, which is on GitHub:

	https://github.com/briandfoy/net-ssh-perl

=head1 AUTHOR

brian d foy, C<< <briandfoy@pobox.com> >>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2027 brian d foy. All rights reserved.

This program is free software; you can redistribute it and/or modify it
under the same terms as Perl itself. The full text of the license is in the
LICENSE file in the distribution.

=cut

my( $login, $key_file, @command ) = @ARGV;
my( $user, $host ) = split /@/, $login || '', 2;
die "Usage: $0 user\@host key_file [command]\n"
	unless $host and defined $key_file;
@command = 'uname -a' unless @command;

my $certificate_file = "$key_file-cert.pub";
my $certificate = Net::SSH::Perl::Key->read_certificate( $certificate_file )
	or die "There's no certificate that I can use in $certificate_file\n";

print 'Certificate: ', $certificate->key_id, "\n";
print 'Good for:    ', join( ', ', $certificate->principals ) || 'any user', "\n";
print 'Valid now:   ', $certificate->is_valid ? 'yes' : 'no', "\n";

my $ssh = Net::SSH::Perl->new( $host,
	'identity_files' => [ $key_file ],               # it finds the certificate itself
	'interactive'    => 1,                           # ask for the key's passphrase
	'options'        => [ 'IdentitiesOnly yes' ],    # don't use ssh-agent
	# 'debug'        => 1,                           # show each thing that it tries
	);
$ssh->login( $user );

my( $out, $err, $exit ) = $ssh->cmd( join ' ', @command );
print $out if defined $out;
print STDERR $err if defined $err;
exit $exit;
