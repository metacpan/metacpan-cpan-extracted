#!/usr/bin/env perl
# An inline CA (ssl_ca_pem, from kubeconfig certificate-authority-data) is the
# only CA a backend trusts - not the cluster CA plus the system bundle or
# Mozilla::CA (k87). Real TLS on 127.0.0.1 against two CAs made here: a server
# certificate signed by the other CA must be rejected even when that CA sits
# in the defaults the TLS stack would otherwise fall back to.
use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/../lib";
use Config;
use File::Temp qw( tempdir );
use IO::Socket::INET;
use IO::Socket::SSL qw( SSL_VERIFY_PEER );
use IO::Socket::SSL::Utils qw( CERT_create PEM_cert2string );
use HTTP::Tiny;
use LWP::Protocol::https;
use Path::Tiny qw( path );
use POSIX ();
use Socket qw( SOL_SOCKET SO_LINGER );

use Kubernetes::REST::HTTPRequest;
use Kubernetes::REST::HTTPTinyIO;
use Kubernetes::REST::LWPIO;

# Where fork is emulated by threads (perlfork, Windows) the forked server sits
# in accept() and cannot be stopped.
plan skip_all => 'fork is emulated here (perlfork): the forked test server cannot be stopped'
    if $Config{d_pseudofork};

my $tmpdir = tempdir(CLEANUP => 1);

# ============================================================================
# Two independent CAs, one server certificate from each, both for 127.0.0.1
# ============================================================================

sub make_ca {
    my ($name) = @_;
    my ($cert, $key) = CERT_create(
        CA      => 1,
        subject => { commonName => $name },
    );
    my $pem  = PEM_cert2string($cert);
    my $file = path($tmpdir, "$name.pem");
    $file->spew_raw($pem);
    return { cert => $cert, key => $key, pem => $pem, file => "$file" };
}

sub make_server_cert {
    my ($ca) = @_;
    my ($cert, $key) = CERT_create(
        subject         => { commonName => '127.0.0.1' },
        subjectAltNames => [ [ IP => '127.0.0.1' ], [ DNS => 'localhost' ] ],
        issuer          => [ $ca->{cert}, $ca->{key} ],
        purpose         => 'server',
    );
    return { cert => $cert, key => $key };
}

my $cluster_ca = make_ca('cluster-ca');
my $foreign_ca = make_ca('foreign-ca');

# ============================================================================
# Forked TLS server: answers 200 "ok" to every request it completes a
# handshake for; a handshake the client aborts is dropped.
# ============================================================================

sub spawn_tls_server {
    my ($server_cert) = @_;
    my $listen = IO::Socket::INET->new(
        Listen => 5, LocalAddr => '127.0.0.1', LocalPort => 0, ReuseAddr => 1,
    ) or die "listen: $!";
    my $port = $listen->sockport;
    my $pid = fork;
    die "fork: $!" unless defined $pid;
    if (!$pid) {
        local $SIG{TERM} = sub { POSIX::_exit(0) };
        # A client that goes away mid-answer must not end the server: no
        # SIGPIPE, and a failed accept (a connection reset before it was
        # taken) is skipped, not the end of the loop.
        local $SIG{PIPE} = 'IGNORE';
        while (1) {
            my $c = $listen->accept or next;
            IO::Socket::SSL->start_SSL($c,
                SSL_server => 1,
                SSL_cert   => $server_cert->{cert},
                SSL_key    => $server_cert->{key},
                Timeout    => 5,
            ) or do { close $c; next };
            while (my $line = <$c>) { last if $line =~ /^\r?\n$/ }
            print {$c} "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\n"
                . "Content-Length: 2\r\nConnection: close\r\n\r\nok";
            close $c;
        }
    }
    close $listen;
    return { port => $port, pid => $pid };
}

sub stop_server { my ($srv) = @_; kill 'TERM', $srv->{pid}; waitpid $srv->{pid}, 0 }

my $cluster_server = spawn_tls_server(make_server_cert($cluster_ca));
my $foreign_server = spawn_tls_server(make_server_cert($foreign_ca));

END {
    stop_server($_) for grep { defined } $cluster_server, $foreign_server;
}

sub fetch {
    my ($io, $server) = @_;
    my $res = $io->call(Kubernetes::REST::HTTPRequest->new(
        method  => 'GET',
        url     => 'https://127.0.0.1:' . $server->{port} . '/version',
        headers => {},
    ));
    return $res;
}

my %backend = (
    HTTPTinyIO => 'Kubernetes::REST::HTTPTinyIO',
    LWPIO      => 'Kubernetes::REST::LWPIO',
);

# ============================================================================
# What the TLS stack falls back to when no CA is given. Each scenario stands
# in for a real system: the foreign CA plays a public CA there.
# ============================================================================

# The system default (IO::Socket::SSL::default_ca, SSL_CERT_FILE/SSL_CERT_DIR):
# HTTP::Tiny takes it, on its own, whenever SSL_options carries no SSL_ca_file.
sub with_system_default {
    my ($ca_file, $code) = @_;
    my $empty_dir = tempdir(DIR => $tmpdir);
    {
        local $ENV{SSL_CERT_FILE} = $ca_file;
        local $ENV{SSL_CERT_DIR}  = $empty_dir;
        IO::Socket::SSL::default_ca(undef);    # detect again from the env
        $code->();
    }
    IO::Socket::SSL::default_ca(undef);
}

# No system default, Mozilla::CA installed: LWP::Protocol::https adds
# Mozilla::CA's bundle as SSL_ca_file whenever ssl_opts carry none.
# $mozilla_file undef: Mozilla::CA is not available either.
sub with_mozilla_only {
    my ($mozilla_file, $code) = @_;
    no warnings 'redefine';
    local *IO::Socket::SSL::default_ca = sub { return };
    local $INC{'Mozilla/CA.pm'} = __FILE__;
    local *Mozilla::CA::SSL_ca_file = sub {
        die "Mozilla::CA is not installed\n" unless defined $mozilla_file;
        return $mozilla_file;
    };
    $code->();
}

# ============================================================================
# The inline CA is trusted
# ============================================================================

for my $name (sort keys %backend) {
    my $class = $backend{$name};

    subtest "$name - ssl_ca_pem: a server of that CA is accepted" => sub {
        my $io = $class->new(ssl_ca_pem => $cluster_ca->{pem});
        my $res = fetch($io, $cluster_server);
        is $res->status, 200, 'handshake and request succeed'
            or diag $res->content;
        is $res->content, 'ok', 'body received';
    };

    subtest "$name - ssl_ca_pem: a server of another CA is rejected" => sub {
        my $io = $class->new(ssl_ca_pem => $cluster_ca->{pem});
        my $res = fetch($io, $foreign_server);
        is $res->status, 599, 'certificate of the foreign CA rejected';
    };
}

# ============================================================================
# The inline CA is the only one trusted - the defaults do not join in
# ============================================================================

for my $name (sort keys %backend) {
    my $class = $backend{$name};

    subtest "$name - ssl_ca_pem replaces the system default CA" => sub {
        with_system_default($foreign_ca->{file}, sub {
            my $io = $class->new(ssl_ca_pem => $cluster_ca->{pem});
            is fetch($io, $foreign_server)->status, 599,
                'server of a CA from the system default rejected';
            my $res = fetch($io, $cluster_server);
            is $res->status, 200, 'server of the inline CA still accepted'
                or diag $res->content;
        });
    };

    subtest "$name - ssl_ca_pem replaces Mozilla::CA" => sub {
        with_mozilla_only($foreign_ca->{file}, sub {
            my $io = $class->new(ssl_ca_pem => $cluster_ca->{pem});
            is fetch($io, $foreign_server)->status, 599,
                'server of a CA from Mozilla::CA rejected';
            my $res = fetch($io, $cluster_server);
            is $res->status, 200, 'server of the inline CA still accepted'
                or diag $res->content;
        });
    };
}

# LWP::Protocol::https dies "Can't verify SSL peers" when it finds neither a
# default CA nor Mozilla::CA - although a CA was given.
subtest 'LWPIO - ssl_ca_pem works without system default and Mozilla::CA' => sub {
    with_mozilla_only(undef, sub {
        my $io = Kubernetes::REST::LWPIO->new(ssl_ca_pem => $cluster_ca->{pem});
        my $res = fetch($io, $cluster_server);
        is $res->status, 200, 'server of the inline CA accepted'
            or diag $res->content;
    });
};

# ============================================================================
# The arguments that reach IO::Socket::SSL, with this machine's real defaults
# ============================================================================

# Built the way HTTP::Tiny::_open_handle builds its handle from the ua.
sub tiny_ssl_args {
    my ($ua, $host) = @_;
    my $handle = HTTP::Tiny::Handle->new(
        SSL_options => $ua->{SSL_options},
        verify_SSL  => $ua->{verify_SSL},
    );
    return $handle->_ssl_args($host);
}

# What LWP::Protocol::https hands to IO::Socket::SSL for this ua.
sub lwp_ssl_args {
    my ($ua) = @_;
    my $proto = LWP::Protocol::create('https', $ua);
    return { $proto->_extra_sock_opts };
}

sub ssl_args {
    my ($io) = @_;
    return $io->isa('Kubernetes::REST::HTTPTinyIO')
        ? tiny_ssl_args($io->ua, '127.0.0.1')
        : lwp_ssl_args($io->ua);
}

for my $name (sort keys %backend) {
    my $class = $backend{$name};

    subtest "$name - ssl_ca_pem: only a file with that CA reaches IO::Socket::SSL" => sub {
        my $io = $class->new(ssl_ca_pem => $cluster_ca->{pem});
        my $args = ssl_args($io);
        my $file = $args->{SSL_ca_file};
        ok defined $file && -f $file, 'SSL_ca_file names a file';
        is +(defined $file && -f $file ? path($file)->slurp_raw : undef), $cluster_ca->{pem},
            'and that file holds exactly the inline CA';
        ok !exists $args->{SSL_ca}, 'no SSL_ca next to it';
        ok !defined $args->{SSL_ca_path}, 'no CA directory next to it';
        is $args->{SSL_verify_mode}, SSL_VERIFY_PEER, 'still verifying';
    };
}

# ============================================================================
# The private CA file
# ============================================================================

for my $name (sort keys %backend) {
    my $class = $backend{$name};

    subtest "$name - the inline CA file: private, gone with the object" => sub {
        my $io = $class->new(ssl_ca_pem => $cluster_ca->{pem});
        my $file = ssl_args($io)->{SSL_ca_file};
        ok defined $file && -f $file, 'file exists once the ua is built'
            or return;
        SKIP: {
            skip 'no Unix permissions on this platform', 1 if $^O eq 'MSWin32';
            is sprintf('%04o', (stat $file)[2] & 07777), '0600',
                'readable and writable by the owner only';
        }
        undef $io;
        ok !-e $file, 'removed when the IO object goes away';
    };

    subtest "$name - ssl_ca_file is passed on as it is" => sub {
        my $io = $class->new(ssl_ca_file => $cluster_ca->{file});
        is ssl_args($io)->{SSL_ca_file}, $cluster_ca->{file}, 'SSL_ca_file is the given path';
    };
}

# ============================================================================
# Unchanged: a CA file path, and verification switched off
# ============================================================================

for my $name (sort keys %backend) {
    my $class = $backend{$name};

    subtest "$name - ssl_ca_file is honoured as before" => sub {
        my $io = $class->new(ssl_ca_file => $cluster_ca->{file});
        is fetch($io, $cluster_server)->status, 200, 'server of that CA accepted';
        is fetch($io, $foreign_server)->status, 599, 'server of another CA rejected';
    };

    subtest "$name - ssl_verify_server => 0 accepts any server" => sub {
        my $io = $class->new(ssl_verify_server => 0, ssl_ca_pem => $cluster_ca->{pem});
        my $res = fetch($io, $foreign_server);
        is $res->status, 200, 'unverified connection to the foreign server'
            or diag $res->content;
    };
}

# The test server outlives clients that go away: a handshake the client aborts
# (the rejecting cases above) and a client that resets the connection before it
# has read the answer. The server then writes into a dead socket (SIGPIPE) or
# its accept() fails; either ended the forked server silently, and every later
# connect got "Connection refused" - the last case here, on slower machines.
subtest 'the TLS test server survives clients that drop the connection' => sub {
    my $server = spawn_tls_server(make_server_cert($cluster_ca));
    for my $n (1 .. 20) {
        my $c = IO::Socket::SSL->new(
            PeerAddr => '127.0.0.1', PeerPort => $server->{port},
            SSL_verify_mode => 0,
        ) or next;
        print {$c} "GET /version HTTP/1.1\r\nHost: x\r\n\r\n";
        # RST on close: the answer meets a connection that is already gone.
        setsockopt $c, SOL_SOCKET, SO_LINGER, pack('ii', 1, 0);
        close $c;
    }
    is kill(0, $server->{pid}), 1, 'the server process is still there';
    my $io = Kubernetes::REST::HTTPTinyIO->new(ssl_ca_pem => $cluster_ca->{pem});
    is fetch($io, $server)->status, 200, 'and still answers';
    stop_server($server);
};

done_testing;
