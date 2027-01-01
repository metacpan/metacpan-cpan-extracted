package DBD::ClickHouse::Parser;

use 5.016;
use strict;
use warnings;

use Encode ();
use DBD::ClickHouse::Types ();

our $VERSION = '0.15';

my %DSN_RESERVED = map { $_ => 1 } qw(
    host hostname port database db
    user username password pwd pass
    ssl tls https compression
    timeout connect_timeout read_timeout write_timeout
    session session_id session_timeout
    bind_mode url path
    ssl_verify ssl_ca_file ssl_ca_path ssl_cert ssl_key ssl_hostname
    utf8 auto_reconnect streaming raw
    batch_size insert_chunk nested
    keep_fixed_padding identifier_quote
    format epoch_dates insert_format insert_rows_per_request
);

sub dsn_reserved { return \%DSN_RESERVED; }

sub parse_bool {
    my ($v, $name) = @_;
    return 1 if !defined $v;
    return 1 if $v =~ /\A(?:1|true|yes|on)\z/i;
    return 0 if $v =~ /\A(?:0|false|no|off)\z/i;
    die "invalid boolean for $name: $v\n";
}

sub parse_compression {
    my ($v, $name) = @_;
    if (!defined $v) {
        return 1;
    }
    if ($v =~ /\Azstd\z/i) {
        return 'zstd';
    }
    if ($v =~ /\Agzip\z/i) {
        return 1;
    }
    if ($v =~ /\A(?:1|true|yes|on)\z/i) {
        return 1;
    }
    if ($v =~ /\A(?:0|false|no|off)\z/i) {
        return 0;
    }
    die "invalid compression for $name: $v (expected 0, 1, gzip, or zstd)\n";
}


sub parse_dsn {
    my ($dsn) = @_;
    $dsn = '' if !defined $dsn;
    my %cfg = (
        host                => 'localhost',
        port                => undef,
        database            => 'default',
        user                => undef,
        password            => undef,
        ssl                 => 0,
        compression         => undef,   # 0.10: off for loopback hosts, on otherwise
        connect_timeout     => 10,
        read_timeout        => 300,
        write_timeout       => 300,
        session_id          => undef,
        session_timeout     => undef,
        bind_mode           => 'client',
        utf8                => 1,
        auto_reconnect      => 1,
        streaming           => 1,
        nested              => 'perl',
        batch_size          => 1000,
        insert_chunk        => 100000,
        format              => 'auto',
        epoch_dates         => 0,
        insert_format       => 'tsv',
        insert_rows_per_request => 0,
        keep_fixed_padding  => 0,
        ssl_verify          => 1,
        ssl_ca_file         => undef,
        ssl_ca_path         => undef,
        ssl_cert            => undef,
        ssl_key             => undef,
        ssl_hostname        => undef,
        settings            => {},
    );

    if ($dsn =~ /\Aurl=(.*)\z/is || $dsn =~ /(?:^|;)\s*url=(.*)\z/is) {
        # Handled after pair splitting so other keys still apply.
    }

    my @pairs = _split_dsn($dsn);
    for my $pair (@pairs) {
        next if $pair eq '';
        my ($k, $v) = split /=/, $pair, 2;
        $k = '' if !defined $k;
        $v = '' if !defined $v;
        $k =~ s/\A\s+|\s+\z//g;
        $v =~ s/\A\s+|\s+\z//g;
        my $lk = lc $k;
        if ($lk eq 'url') {
            my $url = _parse_url($v);
            $cfg{$_} = $url->{$_} for keys %$url;
            next;
        }
        if ($lk eq 'host' || $lk eq 'hostname') { $cfg{host} = $v; next; }
        if ($lk eq 'port') { $cfg{port} = _pos_int($v, 'port'); next; }
        if ($lk eq 'database' || $lk eq 'db') { $cfg{database} = $v; next; }
        if ($lk eq 'user' || $lk eq 'username') { $cfg{user} = $v; next; }
        if ($lk eq 'password' || $lk eq 'pwd' || $lk eq 'pass') { $cfg{password} = $v; next; }
        if ($lk eq 'ssl' || $lk eq 'tls' || $lk eq 'https') {
            $cfg{ssl} = parse_bool($v, $lk);
            next;
        }
        if ($lk eq 'compression') {
            $cfg{compression} = parse_compression($v, $lk);
            next;
        }
        if ($lk eq 'timeout') {
            my $t = _pos_int($v, 'timeout');
            $cfg{connect_timeout} = $t;
            $cfg{read_timeout} = $t;
            $cfg{write_timeout} = $t;
            next;
        }
        if ($lk eq 'connect_timeout') { $cfg{connect_timeout} = _pos_int($v, $lk); next; }
        if ($lk eq 'read_timeout')    { $cfg{read_timeout}    = _pos_int($v, $lk); next; }
        if ($lk eq 'write_timeout')   { $cfg{write_timeout}   = _pos_int($v, $lk); next; }
        if ($lk eq 'session' || $lk eq 'session_id') { $cfg{session_id} = $v; next; }
        if ($lk eq 'session_timeout') { $cfg{session_timeout} = _pos_int($v, $lk); next; }
        if ($lk eq 'bind_mode') {
            die "bind_mode must be client or server\n" unless $v =~ /\A(?:client|server)\z/i;
            $cfg{bind_mode} = lc $v;
            next;
        }
        if ($lk eq 'utf8') { $cfg{utf8} = parse_bool($v, $lk); next; }
        if ($lk eq 'auto_reconnect') { $cfg{auto_reconnect} = parse_bool($v, $lk); next; }
        if ($lk eq 'streaming') { $cfg{streaming} = parse_bool($v, $lk); next; }
        if ($lk eq 'nested') {
            die "nested must be perl, json, or text\n" unless $v =~ /\A(?:perl|json|text)\z/i;
            $cfg{nested} = lc $v;
            next;
        }
        if ($lk eq 'batch_size') { $cfg{batch_size} = _pos_int($v, $lk); next; }
        if ($lk eq 'insert_chunk') { $cfg{insert_chunk} = _pos_int($v, $lk); next; }
        if ($lk eq 'format') { $cfg{format} = parse_format($v); next; }
        if ($lk eq 'epoch_dates') { $cfg{epoch_dates} = parse_bool($v, $lk); next; }
        if ($lk eq 'insert_format') { $cfg{insert_format} = parse_insert_format($v); next; }
        if ($lk eq 'insert_rows_per_request') { $cfg{insert_rows_per_request} = _pos_int($v, $lk); next; }
        if ($lk eq 'keep_fixed_padding') { $cfg{keep_fixed_padding} = parse_bool($v, $lk); next; }
        if ($lk eq 'ssl_verify') { $cfg{ssl_verify} = parse_bool($v, $lk); next; }
        if ($lk eq 'ssl_ca_file') { $cfg{ssl_ca_file} = $v; next; }
        if ($lk eq 'ssl_ca_path') { $cfg{ssl_ca_path} = $v; next; }
        if ($lk eq 'ssl_cert') { $cfg{ssl_cert} = $v; next; }
        if ($lk eq 'ssl_key') { $cfg{ssl_key} = $v; next; }
        if ($lk eq 'ssl_hostname') { $cfg{ssl_hostname} = $v; next; }
        if ($lk eq 'path') { next; }
        if ($DSN_RESERVED{$lk}) { next; }
        die "invalid ClickHouse setting name '$k'\n" unless $k =~ /\A[A-Za-z_][A-Za-z0-9_]*\z/;
        die "ClickHouse setting name 'query' is reserved\n" if lc $k eq 'query';
        $cfg{settings}{$k} = $v;
    }

    if (!defined $cfg{port}) {
        $cfg{port} = $cfg{ssl} ? 8443 : 8123;
    }
    if (!defined $cfg{compression}) {
        $cfg{compression} = is_loopback($cfg{host}) ? 0 : 1;
    }
    return \%cfg;
}

# gzip only costs CPU on the same machine; 0.10 leaves it off for loopback.
sub is_loopback {
    my ($host) = @_;
    return 0 if !defined $host;
    return $host =~ /\A(?:localhost|127(?:\.\d{1,3}){3}|::1|\[::1\]|localhost\.localdomain)\z/i ? 1 : 0;
}

sub parse_format {
    my ($v) = @_;
    $v = lc($v // '');
    $v = 'tsv' if $v eq 'tabseparated';
    $v = 'json' if $v eq 'jsoncompact';
    die "format must be auto, tsv, rowbinary, or json\n" unless $v =~ /\A(?:auto|tsv|rowbinary|json)\z/;
    return $v;
}

sub parse_insert_format {
    my ($v) = @_;
    $v = lc($v // '');
    $v = 'legacy' if $v eq 'json' || $v eq 'values';
    die "insert_format must be tsv or legacy\n" unless $v =~ /\A(?:tsv|legacy)\z/;
    return $v;
}

sub _split_dsn {
    my ($dsn) = @_;
    return () if !defined $dsn || $dsn eq '';
    my @out;
    my $cur = '';
    my $len = length $dsn;
    for (my $i = 0; $i < $len; $i++) {
        my $c = substr($dsn, $i, 1);
        if ($c eq ';') {
            push @out, $cur;
            $cur = '';
            next;
        }
        $cur .= $c;
    }
    push @out, $cur if $cur ne '';
    return @out;
}

sub _parse_url {
    my ($url) = @_;
    my %u;
    if ($url =~ m{\A(https?)://([^/:?#]+)(?::(\d+))?([^?#]*)(?:\?(.*))?\z}i) {
        my ($scheme, $host, $port, undef, $query) = ($1, $2, $3, $4, $5);
        $u{ssl} = lc($scheme) eq 'https' ? 1 : 0;
        $host =~ s/\A\[|\]\z//g;
        $u{host} = $host;
        $u{port} = $port + 0 if defined $port;
        if (defined $query && $query ne '') {
            for my $pair (split /[&;]/, $query) {
                my ($k, $v) = split /=/, $pair, 2;
                next if !defined $k;
                $v = '' if !defined $v;
                $k = _url_unescape($k);
                $v = _url_unescape($v);
                if (lc $k eq 'database') { $u{database} = $v; }
                elsif (lc $k eq 'user' || lc $k eq 'username') { $u{user} = $v; }
            }
        }
        return \%u;
    }
    die "invalid url in DSN: $url\n";
}

sub _url_unescape {
    my ($s) = @_;
    $s =~ s/\+/ /g;
    $s =~ s/%([0-9A-Fa-f]{2})/chr(hex($1))/ge;
    return $s;
}

sub _pos_int {
    my ($v, $name) = @_;
    die "$name must be a non-negative integer\n" unless defined $v && $v =~ /\A\d+\z/;
    return $v + 0;
}

sub quote_ident {
    my ($name) = @_;
    $name = '' if !defined $name;
    $name =~ s/`/``/g;
    return '`' . $name . '`';
}

sub quote_qualified {
    my ($name) = @_;
    my @parts = ref $name eq 'ARRAY' ? @$name : split /\./, $name;
    return join '.', map { quote_ident($_) } @parts;
}

# -------------------------------------------------------------------------
# Statement scanner. Placeholders, comments, strings, and FORMAT.
# -------------------------------------------------------------------------

sub scan_statement {
    my ($sql) = @_;
    $sql = '' if !defined $sql;
    my @parts = ('');
    my $n = 0;
    my @keywords;
    my $format;
    my $pending_format = 0;
    my $i = 0;
    my $len = length $sql;

    while ($i < $len) {
        my $c = substr($sql, $i, 1);

        if ($c eq "'") {
            my $start = $i;
            $i++;
            while ($i < $len) {
                my $d = substr($sql, $i, 1);
                if ($d eq '\\' && $i + 1 < $len) { $i += 2; next; }
                if ($d eq "'") {
                    if ($i + 1 < $len && substr($sql, $i + 1, 1) eq "'") { $i += 2; next; }
                    $i++;
                    last;
                }
                $i++;
            }
            $parts[-1] .= substr($sql, $start, $i - $start);
            $pending_format = 0;
            next;
        }

        if ($c eq '"' || $c eq '`') {
            my $q = $c;
            my $start = $i;
            $i++;
            while ($i < $len) {
                my $d = substr($sql, $i, 1);
                if ($d eq '\\' && $q eq '"' && $i + 1 < $len) { $i += 2; next; }
                if ($d eq $q) {
                    if ($i + 1 < $len && substr($sql, $i + 1, 1) eq $q) { $i += 2; next; }
                    $i++;
                    last;
                }
                $i++;
            }
            $parts[-1] .= substr($sql, $start, $i - $start);
            $pending_format = 0;
            next;
        }

        if ($c eq '-' && $i + 1 < $len && substr($sql, $i + 1, 1) eq '-') {
            my $start = $i;
            my $nl = index($sql, "\n", $i);
            if ($nl < 0) {
                $parts[-1] .= substr($sql, $start);
                last;
            }
            $i = $nl + 1;
            $parts[-1] .= substr($sql, $start, $i - $start);
            next;
        }

        if ($c eq '#') {
            my $start = $i;
            my $nl = index($sql, "\n", $i);
            if ($nl < 0) {
                $parts[-1] .= substr($sql, $start);
                last;
            }
            $i = $nl + 1;
            $parts[-1] .= substr($sql, $start, $i - $start);
            next;
        }

        if ($c eq '/' && $i + 1 < $len && substr($sql, $i + 1, 1) eq '*') {
            my $start = $i;
            my $end = index($sql, '*/', $i + 2);
            if ($end < 0) {
                $parts[-1] .= substr($sql, $start);
                last;
            }
            $i = $end + 2;
            $parts[-1] .= substr($sql, $start, $i - $start);
            next;
        }

        if ($c eq '?') {
            $n++;
            push @parts, '';
            $i++;
            $pending_format = 0;
            next;
        }

        if ($c =~ /[A-Za-z_]/) {
            my $start = $i;
            $i++ while $i < $len && substr($sql, $i, 1) =~ /[A-Za-z0-9_]/;
            my $word = substr($sql, $start, $i - $start);
            $parts[-1] .= $word;
            push @keywords, $word;
            if ($pending_format && !defined $format) {
                $format = $word;
                $pending_format = 0;
            }
            elsif (uc($word) eq 'FORMAT') {
                $pending_format = 1;
            }
            else {
                $pending_format = 0;
            }
            next;
        }

        $parts[-1] .= $c;
        $i++;
        $pending_format = 0 if $c !~ /\s/;
    }

    my $verb = '';
    for my $w (@keywords) {
        my $u = uc $w;
        next if $w =~ /\A\d/;
        $verb = $u;
        last;
    }
    my %seen = map { uc($_) => 1 } @keywords;
    my $read = _is_read_verb($verb, \%seen);

    return {
        parts    => \@parts,
        params   => $n,
        format   => $format,
        verb     => $verb,
        read     => $read,
        keywords => \@keywords,
    };
}

sub _is_read_verb {
    my ($verb, $seen) = @_;
    return 1 if $verb =~ /\A(?:SELECT|SHOW|DESCRIBE|DESC|EXISTS|EXPLAIN|CHECK)\z/;
    if ($verb eq 'WITH') {
        return 0 if $seen->{INSERT} || $seen->{UPDATE} || $seen->{DELETE} || $seen->{ALTER};
        return 1;
    }
    return 0;
}

sub parse_insert_values {
    my ($sql) = @_;
    my $scan = scan_statement($sql);
    return undef unless $scan->{verb} eq 'INSERT';
    return undef if $scan->{params} < 1;
    # The VALUES tuple must be the final parenthesised group and must
    # contain every placeholder. Anything more creative falls back to
    # row-at-a-time execution.
    return undef unless $sql =~ /\bVALUES\b/i;
    my $parts = $scan->{parts};
    my $joined_tail = $parts->[-1];
    return undef unless $joined_tail =~ /\)\s*;?\s*\z/;

    my ($prefix, $tuple) = $sql =~ /\A(.*?\bVALUES\s*)(\(.*\))\s*;?\s*\z/is;
    return undef unless defined $tuple;
    my $inside = scan_statement($tuple);
    return undef unless $inside->{params} == $scan->{params};
    my $pre = scan_statement($prefix);
    return undef if $pre->{params};
    return undef unless _single_paren_group($tuple);
    return {
        prefix => $prefix,
        tuple  => $tuple,
        params => $scan->{params},
    };
}

# True when $s is one parenthesised group, not "(...), (...)".
sub _single_paren_group {
    my ($s) = @_;
    return 0 if !defined $s || $s !~ /\A\(/;
    my $depth = 0;
    my $i = 0;
    my $len = length $s;
    while ($i < $len) {
        my $c = substr($s, $i, 1);
        if ($c eq "'") {
            $i++;
            while ($i < $len) {
                my $d = substr($s, $i, 1);
                if ($d eq '\\' && $i + 1 < $len) { $i += 2; next; }
                if ($d eq "'") {
                    if ($i + 1 < $len && substr($s, $i + 1, 1) eq "'") { $i += 2; next; }
                    $i++;
                    last;
                }
                $i++;
            }
            next;
        }
        if ($c eq '(') {
            $depth++;
        }
        elsif ($c eq ')') {
            $depth--;
            return 0 if $depth < 0;
            return $i == $len - 1 if $depth == 0;
        }
        $i++;
    }
    return 0;
}

sub parse_exception {
    my ($text) = @_;
    $text = '' if !defined $text;
    $text =~ s/\A\s+//;
    my $code;
    my $name;
    my $message = $text;
    if ($text =~ /Code:\s*(\d+)\.\s*(?:DB::Exception:\s*)?(.*)/s) {
        $code = $1 + 0;
        $message = $2;
        $message =~ s/\s+\z//;
        if ($message =~ /\(([A-Z][A-Z0-9_]*)\)\s*(?:\(version\b.*)?\z/s) {
            $name = $1;
        }
    }
    return {
        code    => $code,
        name    => $name,
        message => $message,
        state   => DBD::ClickHouse::Types::sqlstate_for($code),
    };
}

sub extract_stream_exception {
    my ($buf) = @_;
    return undef unless defined $buf && $buf =~ /(?:\A|\n)__exception__\r?\n/;
    if ($buf =~ /(?:\A|\n)__exception__\r?\n([0-9A-Za-z]+)\r?\n(.*)\r?\n(\d+)[ \t]+\1\r?\n__exception__/s) {
        my $msg = $2;
        return parse_exception($msg);
    }
    if ($buf =~ /Code:\s*\d+\./s) {
        my ($chunk) = $buf =~ /(?:\A|\n)__exception__\r?\n[0-9A-Za-z]+\r?\n(.*)/s;
        return parse_exception(defined $chunk ? $chunk : $buf);
    }
    return undef;
}

sub url_encode {
    my ($s) = @_;
    $s = '' if !defined $s;
    $s = Encode::encode('UTF-8', "$s");
    $s =~ s/([^A-Za-z0-9._~-])/sprintf('%%%02X', ord($1))/ge;
    return $s;
}

sub uuid_v4 {
    my $b = '';
    if (open my $fh, '<:raw', '/dev/urandom') {
        read $fh, $b, 16;
        close $fh;
    }
    if (length($b) != 16) {
        $b = pack('S8', map { int(rand(65536)) } 1 .. 8);
    }
    my @o = unpack('C16', $b);
    $o[6] = ($o[6] & 0x0f) | 0x40;
    $o[8] = ($o[8] & 0x3f) | 0x80;
    return sprintf(
        '%02x%02x%02x%02x-%02x%02x-%02x%02x-%02x%02x-%02x%02x%02x%02x%02x%02x',
        @o
    );
}

1;

__END__

=head1 NAME

DBD::ClickHouse::Parser - DSN, SQL placeholder, and exception parsing

=head1 DESCRIPTION

Internal helpers for L<DBD::ClickHouse>. Scans SQL for C<?> placeholders
without treating question marks inside strings, quoted identifiers, or
comments as parameters.

=cut
