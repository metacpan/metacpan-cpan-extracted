package CHMock;

# Reusable offline mock ClickHouse HTTP server for DBD::ClickHouse tests.
# Uses only Perl core modules (plus optional IO::Compress::Zstd when loaded).

use 5.016;
use strict;
use warnings;

use Encode ();
use File::Temp ();
use IO::Compress::Gzip ();
use IO::Uncompress::Gunzip ();
use IO::Socket::INET ();
use JSON::PP ();
use POSIX ();

my @PIDS;
my @FILES;

sub can_mock {
    my $srv = IO::Socket::INET->new(
        Listen    => 1,
        LocalAddr => '127.0.0.1',
        LocalPort => 0,
        Proto     => 'tcp',
        ReuseAddr => 1,
    );
    if (!$srv) {
        return (0, "cannot listen on 127.0.0.1: $!");
    }
    close $srv;
    return (1, '');
}

sub start {
    my ($class, %opt) = @_;
    my $srv = IO::Socket::INET->new(
        Listen    => 16,
        LocalAddr => '127.0.0.1',
        LocalPort => 0,
        Proto     => 'tcp',
        ReuseAddr => 1,
    ) or die "CHMock: cannot listen: $!\n";

    my $port = $srv->sockport;
    my ($fh, $logfile) = File::Temp::tempfile('chmock_XXXXXX', TMPDIR => 1, UNLINK => 0);
    close $fh;
    push @FILES, $logfile;

    my $handler = $opt{handler} || sub { return undef };
    my $timeout = $opt{timeout} || 30;

    my $pid = fork();
    die "CHMock: fork failed: $!\n" unless defined $pid;

    if ($pid == 0) {
        $SIG{ALRM} = sub { POSIX::_exit(0) };
        $SIG{TERM} = sub { POSIX::_exit(0) };
        $SIG{INT}  = sub { POSIX::_exit(0) };
        $SIG{PIPE} = 'IGNORE';
        alarm($timeout);
        _serve($srv, $logfile, $handler, \%opt);
        POSIX::_exit(0);
    }

    close $srv;
    push @PIDS, $pid;

    return bless {
        pid     => $pid,
        port    => $port,
        host    => '127.0.0.1',
        logfile => $logfile,
        stopped => 0,
    }, $class;
}

sub host { return $_[0]->{host}; }
sub port { return $_[0]->{port}; }

sub dsn {
    my ($self, $extra) = @_;
    my $base = "dbi:ClickHouse:host=$self->{host};port=$self->{port}";
    if (defined $extra && $extra ne '') {
        return "$base;$extra";
    }
    return $base;
}

sub requests {
    my ($self) = @_;
    my @reqs;
    if (open my $in, '<', $self->{logfile}) {
        while (my $line = <$in>) {
            chomp $line;
            next if $line eq '';
            my $rec = eval { JSON::PP::decode_json($line) };
            if ($rec) {
                push @reqs, $rec;
            }
        }
        close $in;
    }
    return \@reqs;
}

sub clear_requests {
    my ($self) = @_;
    if (open my $out, '>', $self->{logfile}) {
        close $out;
    }
    return 1;
}

sub stop {
    my ($self) = @_;
    return if $self->{stopped};
    local $?;
    $self->{stopped} = 1;
    if ($self->{pid}) {
        kill 'TERM', $self->{pid};
        waitpid($self->{pid}, 0);
    }
    if ($self->{logfile} && -e $self->{logfile}) {
        unlink $self->{logfile};
    }
    return 1;
}

sub DESTROY {
    my ($self) = @_;
    eval { $self->stop };
}

END {
    local $?;
    for my $p (@PIDS) {
        if ($p) {
            kill 'TERM', $p;
            waitpid($p, 0);
        }
    }
    for my $f (@FILES) {
        unlink $f if defined $f && -e $f;
    }
}

sub _urldecode {
    my ($s) = @_;
    return '' if !defined $s;
    $s =~ s/\+/ /g;
    $s =~ s/%([0-9A-Fa-f]{2})/chr(hex($1))/eg;
    return $s;
}

sub _parse_qs {
    my ($qs) = @_;
    my %p;
    return \%p if !defined $qs || $qs eq '';
    for my $pair (split /&/, $qs) {
        next if $pair eq '';
        my ($k, $v) = split /=/, $pair, 2;
        $p{_urldecode($k)} = _urldecode(defined $v ? $v : '');
    }
    return \%p;
}

sub _serve {
    my ($srv, $logfile, $handler, $opt) = @_;
    my $req_num = 0;
    while (my $client = $srv->accept) {
        $client->autoflush(1);
        binmode $client;
        while (1) {
            my $req_line = <$client>;
            last unless defined $req_line;
            $req_line =~ s/\r?\n\z//;
            last if $req_line eq '';

            my ($method, $target, $proto) = split /\s+/, $req_line, 3;
            my ($path, $qs) = split /\?/, ($target // '/'), 2;
            my $params = _parse_qs($qs);

            my %headers;
            while (my $line = <$client>) {
                last if $line eq "\r\n" || $line eq "\n";
                $line =~ s/\r?\n\z//;
                if ($line =~ /\A([^:]+):\s*(.*)\z/) {
                    $headers{lc $1} = $2;
                }
            }

            my $raw_body = '';
            my $te = lc($headers{'transfer-encoding'} // '');
            if ($te =~ /\bchunked\b/) {
                my $truncated = 0;
                while (1) {
                    my $sz_line = <$client>;
                    if (!defined $sz_line) {
                        $truncated = 1;
                        last;
                    }
                    $sz_line =~ s/[;\r\n].*\z//s;
                    my $sz = hex($sz_line);
                    last if $sz == 0;
                    my $got = '';
                    while (length($got) < $sz) {
                        my $n = read($client, my $buf, $sz - length($got));
                        if (!$n) {
                            $truncated = 1;
                            last;
                        }
                        $got .= $buf;
                    }
                    last if $truncated;
                    $raw_body .= $got;
                    <$client>;
                }
                if ($truncated) {
                    last;
                }
                while (my $tr = <$client>) {
                    last if $tr eq "\r\n" || $tr eq "\n";
                }
            }
            elsif (defined $headers{'content-length'} && $headers{'content-length'} =~ /\A\d+\z/) {
                my $need = $headers{'content-length'} + 0;
                while (length($raw_body) < $need) {
                    my $n = read($client, my $buf, $need - length($raw_body));
                    last if !$n;
                    $raw_body .= $buf;
                }
            }

            my $body = $raw_body;
            my $ce = lc($headers{'content-encoding'} // '');
            if ($ce eq 'gzip' && length($raw_body)) {
                my $out = '';
                IO::Uncompress::Gunzip::gunzip(\$raw_body, \$out);
                $body = $out;
            }
            elsif ($ce eq 'zstd' && length($raw_body)) {
                if (eval { require IO::Uncompress::UnZstd; 1 }) {
                    my $out = '';
                    IO::Uncompress::UnZstd::unzstd(\$raw_body, \$out);
                    $body = $out;
                }
            }

            $req_num++;
            my $sql = defined $params->{query} ? $params->{query} : $body;
            my $req = {
                num              => $req_num,
                method           => $method,
                path             => $path,
                target           => $target,
                params           => $params,
                headers          => \%headers,
                body             => (eval { Encode::decode('UTF-8', $body, Encode::FB_CROAK()) } // $body),
                raw_body_len     => length($raw_body),
                content_encoding => $ce,
                sql              => $sql,
            };

            if (open my $lf, '>>', $logfile) {
                print {$lf} JSON::PP::encode_json($req) . "\n";
                close $lf;
            }

            my $resp = $handler->($req);
            if (!defined $resp && $sql =~ /\ASELECT\s+version\(\)/i) {
                $resp = {
                    status  => 200,
                    headers => {
                        'X-ClickHouse-Format'              => 'JSONCompactEachRowWithNamesAndTypes',
                        'X-ClickHouse-Server-Display-Name' => 'mock-ch',
                        'X-ClickHouse-Timezone'            => ($opt->{server_tz} || 'UTC'),
                        'X-ClickHouse-Query-Id'            => ($params->{query_id} || 'mock-qid'),
                        'X-ClickHouse-Summary'             => '{"read_rows":"1","read_bytes":"8","written_rows":"0","written_bytes":"0","total_rows_to_read":"1"}',
                    },
                    body => qq(["version()"]\n["String"]\n["25.8.1.1"]\n),
                };
            }
            if (!defined $resp) {
                $resp = {
                    status => 200,
                    body   => '',
                };
            }

            if (defined $resp->{raw}) {
                print {$client} $resp->{raw};
                last if $resp->{close};
                next;
            }

            my $status  = $resp->{status} // 200;
            my $reason  = $resp->{reason} // ($status == 200 ? 'OK' : 'Error');
            my $rbody   = defined $resp->{body} ? $resp->{body} : '';
            my %rh      = %{ $resp->{headers} || {} };
            my $qid     = $params->{query_id};
            if (defined $qid && !exists $rh{'X-ClickHouse-Query-Id'}) {
                $rh{'X-ClickHouse-Query-Id'} = $qid;
            }

            my $comp = $resp->{compress};
            if (!defined $comp && $resp->{auto_compress}) {
                my $ae = lc($headers{'accept-encoding'} // '');
                if ($ae =~ /\bzstd\b/ && eval { require IO::Compress::Zstd; 1 }) {
                    $comp = 'zstd';
                }
                elsif ($ae =~ /\bgzip\b/) {
                    $comp = 'gzip';
                }
            }
            if ($comp && $comp eq 'zstd') {
                require IO::Compress::Zstd;
                my $z = '';
                IO::Compress::Zstd::zstd(\$rbody, \$z, Level => 3);
                $rbody = $z;
                $rh{'Content-Encoding'} = 'zstd';
            }
            elsif ($comp && $comp eq 'gzip') {
                my $g = '';
                IO::Compress::Gzip::gzip(\$rbody, \$g);
                $rbody = $g;
                $rh{'Content-Encoding'} = 'gzip';
            }

            my $close_conn = $resp->{close} || $resp->{eof} || lc($headers{connection} // '') eq 'close';
            my @lines = ("HTTP/1.1 $status $reason");
            for my $k (sort keys %rh) {
                push @lines, "$k: $rh{$k}";
            }
            if ($resp->{chunked}) {
                push @lines, 'Transfer-Encoding: chunked';
            }
            elsif (!$resp->{eof}) {
                push @lines, 'Content-Length: ' . length($rbody);
            }
            if ($close_conn) {
                push @lines, 'Connection: close';
            }
            print {$client} join("\r\n", @lines) . "\r\n\r\n";

            if ($resp->{chunked}) {
                my $csz = $resp->{chunk_size} || 16;
                my $pos = 0;
                while ($pos < length($rbody)) {
                    my $piece = substr($rbody, $pos, $csz);
                    $pos += length($piece);
                    print {$client} sprintf('%x', length($piece)) . "\r\n" . $piece . "\r\n";
                }
                print {$client} "0\r\n\r\n";
            }
            else {
                print {$client} $rbody if length($rbody);
            }

            last if $close_conn;
        }
        close $client;
    }
}

1;

