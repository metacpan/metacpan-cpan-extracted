#!/usr/bin/env perl
# t/sendmail_dkim.t -- DKIM signing in the sendmail backend

use strict;
use warnings;

use File::Spec;
use File::Temp qw(tempdir);
use Test::Needs 'Email::Sender::Transport::SMTP', 'Email::Simple';

use Test::Mockingbird;
use Test::Most;

use Log::Abstraction;

my $have_dkim = eval { require Mail::DKIM::Signer; 1 };
my $have_crypto = eval { require Crypt::OpenSSL::RSA; 1 };

my $dir = tempdir(CLEANUP => 1);

subtest 'dkim option is validated' => sub {
	my @bad = (
		[ 'not a hash', qr/sendmail dkim must be a hash reference/ ],
		[ {}, qr/sendmail dkim domain is not a valid non-empty string/ ],
		[ { domain => 'example.com', selector => '202611' },
			qr/sendmail dkim keyfile is not a valid non-empty string/ ],
		[ { domain => 'example.com', selector => '20 2611', keyfile => '/tmp/key' },
			qr/sendmail dkim selector is not a valid non-empty string/ ],
		[ { domain => 'example.com', selector => '202611', keyfile => "/tmp/key\r\n" },
			qr/sendmail dkim keyfile is not a valid non-empty string/ ],
	);
	for my $case (@bad) {
		throws_ok(
			sub {
				Log::Abstraction->new(logger => {
					sendmail => { to => 'ops@example.com', dkim => $case->[0] },
				});
			},
			$case->[1],
			'invalid dkim configuration croaks',
		);
	}

	lives_ok(
		sub {
			Log::Abstraction->new(logger => {
				sendmail => {
					to => 'ops@example.com',
					dkim => {
						domain => 'example.com',
						selector => '202611',
						keyfile => File::Spec->catfile($dir, 'key.private'),
					},
				},
			});
		},
		'a complete dkim hash is accepted',
	);
};

subtest 'unsigned by default' => sub {
	my @sent;
	my $guard = Test::Mockingbird::mock_scoped('Email::Sender::Transport::SMTP::send_email' => sub {
		push @sent, $_[1]->as_string();
		return 1;
	});

	my $log = Log::Abstraction->new(logger => {
		sendmail => {
			to => 'ops@example.com',
			from => 'logger@example.com',
			subject => 'Alert',
		},
	}, level => 'debug');
	$log->warn('hello');

	is(scalar(@sent), 1, 'one email sent');
	unlike($sent[0], qr/^DKIM-Signature:/m, 'no signature without dkim config');
};

subtest 'signed when configured' => sub {
	plan skip_all => 'Mail::DKIM and Crypt::OpenSSL::RSA are needed to sign'
		unless($have_dkim && $have_crypto);

	my $keyfile = File::Spec->catfile($dir, 'test.private');
	open(my $fh, '>', $keyfile) or die "Cannot write $keyfile: $!";
	print $fh Crypt::OpenSSL::RSA->generate_key(1024)->get_private_key_string();
	close($fh) or die "Cannot close $keyfile: $!";

	my @sent;
	my $guard = Test::Mockingbird::mock_scoped('Email::Sender::Transport::SMTP::send_email' => sub {
		push @sent, $_[1]->as_string();
		return 1;
	});

	my $log = Log::Abstraction->new(logger => {
		sendmail => {
			to => 'ops@example.com',
			from => 'logger@example.com',
			subject => 'Alert',
			dkim => {
				domain => 'example.com',
				selector => '202611',
				keyfile => $keyfile,
			},
		},
	}, level => 'debug');
	$log->warn('hello');

	is(scalar(@sent), 1, 'one email sent');
	my ($signature) = $sent[0] =~ /^(DKIM-Signature:.*(?:\r\n[ \t].*)*)/m;
	ok(defined($signature), 'a signature was added');
	like($signature, qr/\bv=1\b/, 'DKIM version');
	like($signature, qr/\ba=rsa-sha256\b/, 'signed with SHA-256');
	like($signature, qr/\bc=relaxed\/relaxed\b/, 'relaxed canonicalisation');
	like($signature, qr/\bd=example\.com\b/, 'signed for the configured domain');
	like($signature, qr/\bs=202611\b/, 'signed with the configured selector');
	like($sent[0], qr/\r\n\r\nhello\r?\n?\z/, 'the body follows the signature with CRLF line endings');
};

subtest 'an unreadable key sends unsigned' => sub {
	my @sent;
	my @warnings;
	my $guard = Test::Mockingbird::mock_scoped('Email::Sender::Transport::SMTP::send_email' => sub {
		push @sent, $_[1]->as_string();
		return 1;
	});

	my $log = Log::Abstraction->new(logger => {
		sendmail => {
			to => 'ops@example.com',
			from => 'logger@example.com',
			dkim => {
				domain => 'example.com',
				selector => '202611',
				keyfile => File::Spec->catfile($dir, 'missing.private'),
			},
		},
	}, level => 'debug');

	{
		local $SIG{'__WARN__'} = sub { push @warnings, @_ };
		$log->warn('hello');
	}

	is(scalar(@sent), 1, 'the message is still sent');
	ok(scalar(grep { /is not readable/ } @warnings), 'the unreadable key is reported');
	unlike($sent[0], qr/^DKIM-Signature:/m, 'nothing is signed without a readable key');
};

subtest 'a corrupt key sends unsigned' => sub {
	plan skip_all => 'Mail::DKIM and Crypt::OpenSSL::RSA are needed to sign'
		unless($have_dkim && $have_crypto);

	my $keyfile = File::Spec->catfile($dir, 'corrupt.private');
	open(my $fh, '>', $keyfile) or die "Cannot write $keyfile: $!";
	print $fh "not a key\n";
	close($fh) or die "Cannot close $keyfile: $!";

	my @sent;
	my @warnings;
	my $guard = Test::Mockingbird::mock_scoped('Email::Sender::Transport::SMTP::send_email' => sub {
		push @sent, $_[1]->as_string();
		return 1;
	});

	my $log = Log::Abstraction->new(logger => {
		sendmail => {
			to => 'ops@example.com',
			from => 'logger@example.com',
			dkim => {
				domain => 'example.com',
				selector => '202611',
				keyfile => $keyfile,
			},
		},
	}, level => 'debug');

	{
		local $SIG{'__WARN__'} = sub { push @warnings, @_ };
		lives_ok(sub { $log->warn('hello') }, 'logging does not die');
	}

	is(scalar(@sent), 1, 'the message is still sent');
	ok(scalar(grep { /sending unsigned/ } @warnings), 'the signing failure is reported');
	unlike($sent[0], qr/^DKIM-Signature:/m, 'nothing is signed with a corrupt key');
};

done_testing();
