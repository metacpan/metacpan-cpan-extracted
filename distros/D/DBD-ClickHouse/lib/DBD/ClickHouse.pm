package DBD::ClickHouse;

use 5.016;
use strict;
use warnings;

use Carp qw(carp croak);
use Encode ();
use JSON::PP ();

use DBD::ClickHouse::Format ();
use DBD::ClickHouse::HTTP ();
use DBD::ClickHouse::Parser ();
use DBD::ClickHouse::Types ();

our $VERSION = '0.15';

my $drh;
my %PASSWORD;
my $NEXT_ID = 0;
my $JSON;
my $JSON_BACKEND;
my $METHODS_INSTALLED;

my $RESULT_FORMAT = 'JSONCompactEachRowWithNamesAndTypes';
my %FORMAT_NAME = (
    json      => $RESULT_FORMAT,
    tsv       => 'TabSeparatedWithNamesAndTypes',
    rowbinary => 'RowBinaryWithNamesAndTypes',
);
my %FORMAT_KEY = map { uc($FORMAT_NAME{$_}) => $_ } keys %FORMAT_NAME;
sub format_name { return $FORMAT_NAME{ $_[0] // 'json' } }

# Column types whose TabSeparated text is not a plain scalar. A result with
# any of these is decoded from JSON instead (the statement is re-sent).
sub _tsv_unsafe_type {
    my ($type) = @_;
    my $info = ref $type ? $type : DBD::ClickHouse::Types::parse_type($type);
    my $b = $info->{base} // '';
    return 1 if DBD::ClickHouse::Types::is_complex_base($b);
    return 1 if $b =~ /\A(?:AggregateFunction|SimpleAggregateFunction|Point|Ring|LineString|MultiLineString|Polygon|MultiPolygon|Geometry|Object|Nothing|QBit)\z/;
    return 0;
}
my $SERVER_PARAM_LIMIT = 32768;

sub _load_json {
    my ($mod) = @_;
    my $ok = eval {
        if    ($mod eq 'Cpanel::JSON::XS') { require Cpanel::JSON::XS }
        elsif ($mod eq 'JSON::XS')         { require JSON::XS }
        else                               { require JSON::PP }
        1;
    };
    return $ok ? $mod : undef;
}

sub _json {
    return $JSON if $JSON;
    my $pref = $ENV{DBD_CLICKHOUSE_JSON} // '';
    my @order;
    if    ($pref =~ /\Acpanel\z/i)              { @order = qw(Cpanel::JSON::XS JSON::PP) }
    elsif ($pref =~ /\A(?:xs|JSON::XS)\z/i)     { @order = qw(JSON::XS JSON::PP) }
    elsif ($pref =~ /\A(?:pp|JSON::PP)\z/i)     { @order = qw(JSON::PP) }
    else                                        { @order = qw(Cpanel::JSON::XS JSON::XS JSON::PP) }
    my $mod;
    for my $candidate (@order) {
        $mod = _load_json($candidate);
        last if $mod;
    }
    die "DBD::ClickHouse: no JSON decoder available\n" if !$mod;
    $JSON = $mod->new->utf8(1);
    $JSON_BACKEND = $mod;
    return $JSON;
}

sub json_backend {
    _json();
    return $JSON_BACKEND;
}

sub driver {
    return $drh if $drh;
    my ($class, $attr) = @_;
    $class .= '::dr';
    unless ($METHODS_INSTALLED++) {
        local $SIG{__WARN__} = sub {
            my ($msg) = @_;
            return if $msg =~ /not associated with a registered driver/;
            warn $msg;
        };
        DBD::ClickHouse::db->install_method('clickhouse_insert');
        DBD::ClickHouse::db->install_method('clickhouse_reset_connection');
        DBD::ClickHouse::st->install_method('clickhouse_fetch_batch');
    }
    $drh = DBI::_new_drh($class, {
        Name        => 'ClickHouse',
        Version     => $VERSION,
        Attribution => "DBD::ClickHouse $VERSION by DBD::ClickHouse authors/contributors",
    });
    return $drh;
}

sub CLONE {
    undef $drh;
    undef $JSON;
    undef $JSON_BACKEND;
}

# -------------------------------------------------------------------------
# Shared helpers
# -------------------------------------------------------------------------

sub _fail {
    my ($h, $code, $msg, $state) = @_;
    $msg = 'unknown ClickHouse error' if !defined $msg || $msg eq '';
    $msg =~ s/\s+\z//;
    if (length($msg) > 2000) {
        $msg =~ s/\s+/ /g;
        $msg = substr($msg, 0, 2000) . '...';
    }
    $state = 'HY000' if !defined $state || $state eq '';
    if (!defined $code || $code eq '' || $code !~ /\A-?\d+\z/ || $code == 0) {
        $code = -1;
    }
    return $h->set_err($code + 0, $msg, $state);
}

sub _fail_http {
    my ($h, $err) = @_;
    my $msg = "$err";
    $msg =~ s/\s+\z//;
    my $kind = ref($err) && $err->can('kind') ? $err->kind : '';
    if ($kind eq 'timeout') {
        return _fail($h, -2, "DBD::ClickHouse: $msg", 'HYT00');
    }
    if ($kind eq 'connect') {
        return _fail($h, -1, "DBD::ClickHouse: $msg", '08001');
    }
    return _fail($h, -3, "DBD::ClickHouse: $msg", '08S01');
}

sub _fail_server {
    my ($h, $status, $headers, $body, $internal) = @_;
    $headers ||= {};
    $body = '' if !defined $body;
    my $parsed = DBD::ClickHouse::Parser::extract_stream_exception($body)
        || DBD::ClickHouse::Parser::parse_exception($body);
    my $code = $headers->{'x-clickhouse-exception-code'};
    $code = $parsed->{code} if (!defined $code || $code eq '') && defined $parsed->{code};
    $code = ($code =~ /\A-?\d+\z/) ? $code + 0 : undef if defined $code;
    my $state = DBD::ClickHouse::Types::sqlstate_for($code);
    my $message = $parsed->{message};
    $message = '' if !defined $message;
    $message =~ s/\s+\z//;
    if ($message eq '' && $status) {
        $message = "HTTP $status from ClickHouse";
    }
    elsif (defined $code && $message !~ /\ACode:\s*\Q$code\E\b/) {
        my $name = $parsed->{name} ? " ($parsed->{name})" : '';
        $message = "Code: $code$name. $message";
    }
    my $dbh = _dbh_of($h);
    if ($dbh) {
        $dbh->{ch_exception_name} = $parsed->{name} unless $internal;
    }
    if (!$h->{ch}) {
        $h->{ch_exception_name} = $parsed->{name};
    }
    return _fail($h, $code, $message, $state);
}

sub _dbh_of {
    my ($h) = @_;
    return $h if $h && ref($h->{ch}) eq 'HASH';
    return $h->{Database} if $h && $h->{Database};
    return undef;
}

sub _password_of {
    my ($dbh) = @_;
    return undef if !$dbh || !defined $dbh->{ch_id};
    return $PASSWORD{$dbh->{ch_id}};
}

sub _forget_password {
    my ($dbh) = @_;
    delete $PASSWORD{$dbh->{ch_id}} if $dbh && defined $dbh->{ch_id};
}

sub _reject_header_value {
    my ($h, $what, $value) = @_;
    return 1 if !defined $value || $value !~ /[\r\n]/;
    _fail($h, -1, "DBD::ClickHouse: $what contains a carriage return or line feed", '08001');
    return 0;
}

sub _auth_headers {
    my ($h, $dbh) = @_;
    my %hdr;
    my $user = $dbh->{ch}{user};
    my $pass = _password_of($dbh);
    if (defined $user && $user ne '') {
        return if !_reject_header_value($h, 'username', $user);
        $hdr{'X-ClickHouse-User'} = $user;
    }
    if (defined $pass && $pass ne '') {
        return if !_reject_header_value($h, 'password', $pass);
        $hdr{'X-ClickHouse-Key'} = $pass;
    }
    return \%hdr;
}

sub _numify_summary {
    my ($data) = @_;
    return {} if ref $data ne 'HASH';
    my %out;
    for my $k (keys %$data) {
        my $v = $data->{$k};
        if (!defined $v || ref $v) {
            $out{$k} = $v;
            next;
        }
        my $n = DBD::ClickHouse::Types::integer_perl("$v");
        $out{$k} = defined $n ? $n : $v;
    }
    return \%out;
}

sub _parse_summary {
    my ($headers) = @_;
    my $raw = $headers->{'x-clickhouse-summary'} or return {};
    my $data = eval { _json()->decode($raw) };
    return {} if $@ || ref $data ne 'HASH';
    return _numify_summary($data);
}

sub _trunc {
    my ($s, $n) = @_;
    $n ||= 2000;
    $s = '' if !defined $s;
    return $s if length($s) <= $n;
    return substr($s, 0, $n) . '...';
}

sub _query_id_for {
    my ($explicit) = @_;
    my $id = $explicit;
    if (!defined $id || $id eq '') {
        $id = DBD::ClickHouse::Parser::uuid_v4();
    }
    die "invalid query_id '$id' (use letters, digits, underscore, hyphen)\n"
        unless $id =~ /\A[A-Za-z0-9_-]{1,128}\z/;
    return $id;
}

sub _bind_type {
    my ($value, $attr) = @_;
    my $type;
    if (ref $attr eq 'HASH') {
        $type = $attr->{clickhouse_type} if defined $attr->{clickhouse_type} && $attr->{clickhouse_type} ne '';
        if (!defined $type && defined $attr->{TYPE}) {
            $type = _sql_type_to_ch($attr->{TYPE});
        }
    }
    elsif (defined $attr && !ref $attr && $attr =~ /\A-?\d+\z/) {
        $type = _sql_type_to_ch($attr + 0);
    }
    $type = DBD::ClickHouse::Types::infer_ch_type($value) if !defined $type || $type eq '';
    if (!defined $value && $type !~ /\ANullable\b/) {
        $type = "Nullable($type)";
    }
    return DBD::ClickHouse::Types::assert_type($type);
}

sub _sql_type_to_ch {
    my ($sql_type) = @_;
    return undef if !defined $sql_type;
    my $n = $sql_type + 0;
    return 'Int64'    if $n == DBD::ClickHouse::Types::sql_tinyint()
                      || $n == DBD::ClickHouse::Types::sql_smallint()
                      || $n == DBD::ClickHouse::Types::sql_integer()
                      || $n == DBD::ClickHouse::Types::sql_bigint();
    return 'Float64'  if $n == DBD::ClickHouse::Types::sql_float()
                      || $n == DBD::ClickHouse::Types::sql_double();
    return 'Float32'  if $n == DBD::ClickHouse::Types::sql_real();
    return 'Decimal(38, 18)' if $n == DBD::ClickHouse::Types::sql_decimal()
                             || $n == DBD::ClickHouse::Types::sql_numeric();
    return 'Bool'     if $n == DBD::ClickHouse::Types::sql_boolean()
                      || $n == DBD::ClickHouse::Types::sql_bit();
    return 'Date'     if $n == DBD::ClickHouse::Types::sql_date()
                      || $n == DBD::ClickHouse::Types::sql_type_date();
    return 'DateTime' if $n == DBD::ClickHouse::Types::sql_timestamp()
                      || $n == DBD::ClickHouse::Types::sql_type_ts();
    return 'String';
}

sub _render {
    my ($scan, $values, $attrs, $mode) = @_;
    my $n = $scan->{params};
    my $parts = $scan->{parts};
    $values ||= [];
    $attrs  ||= [];
    if (($mode || '') eq 'server') {
        my $sql = '';
        my %params;
        my $payload = 0;
        for my $i (0 .. $n - 1) {
            $sql .= $parts->[$i];
            my $name = sprintf('p%d', $i + 1);
            my $type = _bind_type($values->[$i], $attrs->[$i]);
            my $text = DBD::ClickHouse::Types::param_text($values->[$i], $type);
            $params{$name} = $text;
            $payload += length($text);
            $sql .= "{$name:$type}";
        }
        $sql .= $parts->[-1];
        if ($payload > $SERVER_PARAM_LIMIT) {
            my $client = _render($scan, $values, $attrs, 'client');
            $client->{fallback} = 1;
            return $client;
        }
        return { sql => $sql, mode => 'server', params => \%params };
    }
    my $sql = '';
    for my $i (0 .. $n - 1) {
        $sql .= $parts->[$i];
        $sql .= DBD::ClickHouse::Types::sql_literal($values->[$i], $attrs->[$i]);
    }
    $sql .= $parts->[-1];
    return { sql => $sql, mode => 'client', params => {} };
}

sub render_sql {
    my ($sql, $values, $attrs, $mode) = @_;
    my $scan = DBD::ClickHouse::Parser::scan_statement($sql);
    return _render($scan, $values, $attrs, $mode || 'client');
}

sub decode_json_compact {
    my ($body) = @_;
    $body = '' if !defined $body;
    # HTTP delivers octets. A Unicode Perl string (the UTF8 flag) is encoded
    # first so the JSON decoder's utf8 mode sees well-formed UTF-8, including
    # when a caller built the body from characters.
    $body = Encode::encode('UTF-8', $body) if utf8::is_utf8($body);
    $body =~ s/\A\xEF\xBB\xBF//;
    if ($body =~ /\A\s*\z/) {
        return { empty => 1 };
    }
    if ($body =~ /\A\s*Code:\s*\d+/ || $body =~ /(?:\A|\n)__exception__\r?\n/) {
        my $parsed = DBD::ClickHouse::Parser::extract_stream_exception($body)
            || DBD::ClickHouse::Parser::parse_exception($body);
        return { error => 1, %$parsed, body => $body };
    }
    my @lines = split /\r?\n/, $body, -1;
    pop @lines if @lines && $lines[-1] eq '';
    @lines = grep { $_ ne '' } @lines;
    if (!@lines || $lines[0] !~ /\A\s*\[/) {
        my $parsed = DBD::ClickHouse::Parser::parse_exception($body);
        return { error => 1, %$parsed, body => $body };
    }
    if (@lines < 2) {
        return { error => 1, message => 'truncated JSONCompact result', body => $body };
    }
    my $json = _json();
    my $names = eval { $json->decode($lines[0]) };
    return { error => 1, message => "result header is not JSON: $@", body => $body } if $@;
    my $types = eval { $json->decode($lines[1]) };
    return { error => 1, message => "result types are not JSON: $@", body => $body } if $@;
    return { error => 1, message => 'result header is not a JSON array', body => $body }
        if ref $names ne 'ARRAY' || ref $types ne 'ARRAY';
    my @rows;
    for my $i (2 .. $#lines) {
        my $vals = eval { $json->decode($lines[$i]) };
        if ($@ || ref $vals ne 'ARRAY') {
            my $snippet = _trunc($lines[$i], 180);
            my $why = $@ ? "$@" : 'row is not a JSON array';
            $why =~ s/\s+\z//;
            return { error => 1, message => "cannot decode result row: $why ($snippet)", body => $body };
        }
        push @rows, $vals;
    }
    return { names => $names, types => [ map { "$_" } @$types ], raw_rows => \@rows };
}

sub _column_arrays {
    my ($types) = @_;
    my (@code, @prec, @scale, @null, @isnum, @info);
    for my $t (@$types) {
        my $meta = DBD::ClickHouse::Types::type_meta($t);
        push @code, $meta->{type_code};
        push @prec, $meta->{precision};
        push @scale, $meta->{scale};
        push @null, $meta->{nullable} ? 1 : 0;
        push @isnum, $meta->{is_num} ? 1 : 0;
        push @info, $meta->{info};
    }
    return (\@code, \@prec, \@scale, \@null, \@isnum, \@info);
}

sub _assign_columns {
    my ($sth, $names, $types) = @_;
    $names = [ map { defined $_ ? "$_" : '' } @$names ];
    $types = [ map { defined $_ ? "$_" : 'String' } @$types ];
    my ($code, $prec, $scale, $null, $isnum, $info) = _column_arrays($types);
    $sth->{NAME} = $names;
    $sth->{TYPE} = $code;
    $sth->{PRECISION} = $prec;
    $sth->{SCALE} = $scale;
    $sth->{NULLABLE} = $null;
    $sth->{ch_types} = $types;
    $sth->{ch_is_num} = $isnum;
    $sth->{ch_typeinfo} = $info;
    $sth->{ch_max_length} = [ (0) x @$names ];
    $sth->STORE('NUM_OF_FIELDS' => scalar @$names);
    return 1;
}

sub _note_lengths {
    my ($sth, $row) = @_;
    my $max = $sth->{ch_max_length} or return;
    my $info = $sth->{ch_typeinfo} || [];
    for my $i (0 .. $#$row) {
        next if !defined $row->[$i] || ref $row->[$i];
        # length() on a number stringifies it. Skip kinds that are numbers
        # so a wide numeric result does not build a decimal for every cell.
        my $kind = ref($info->[$i]) eq 'HASH' ? ($info->[$i]{fast} // '') : '';
        next if $kind eq 'i32' || $kind eq 'int' || $kind eq 'f32' || $kind eq 'f64' || $kind eq 'bool';
        my $n = length $row->[$i];
        $max->[$i] = $n if $n > ($max->[$i] || 0);
    }
}

sub _coerce_opt {
    my ($sth, $dbh) = @_;
    my $nested = $sth->{ch_nested} || $dbh->{ch}{nested} || 'perl';
    my $chop = eval { $sth->FETCH('ChopBlanks') } ? 1 : 0;
    return {
        nested => $nested,
        chop_blanks => $chop,
        keep_fixed_padding => $sth->{ch_keep_fixed} ? 1 : 0,
    };
}

sub _coerce_rows {
    my ($sth, $list) = @_;
    my $info = $sth->{ch_typeinfo} || [];
    my $opt = $sth->{ch_coerce_opt} || {};
    my $rows = DBD::ClickHouse::Types::coerce_rows($list, $info, $opt, $sth->{ch_max_length});
    # The straight-line decoder already updated string and date widths.
    if (!$info->[0] || !$info->[0]{_row_ran}) {
        _note_lengths($sth, $_) for @$rows;
    }
    return $rows;
}

sub _coerce_row {
    my ($sth, $vals) = @_;
    return _coerce_rows($sth, [$vals])->[0];
}

sub _merged_settings {
    my ($dbh, $sth) = @_;
    my %s = %{ $dbh->{ch}{settings} || {} };
    if ($sth && $sth->{ch_settings}) {
        $s{$_} = $sth->{ch_settings}{$_} for keys %{ $sth->{ch_settings} };
    }
    for my $drop (qw(query query_id session_id session_timeout database user password)) {
        delete $s{$drop};
    }
    return \%s;
}

sub _validate_settings {
    my ($settings) = @_;
    die "clickhouse_settings must be a hash reference\n" if ref $settings ne 'HASH';
    for my $k (keys %$settings) {
        die "invalid ClickHouse setting name '$k'\n" unless $k =~ /\A[A-Za-z_][A-Za-z0-9_]*\z/;
        die "ClickHouse setting name 'query' is reserved\n" if lc $k eq 'query';
    }
    return $settings;
}

sub _compression_codec {
    my ($cfg) = @_;
    my $c = $cfg ? $cfg->{compression} : 0;
    if (!$c) {
        return '';
    }
    if ($c eq 'zstd') {
        return 'zstd';
    }
    return 'gzip';
}

sub _request_params {
    my ($dbh, $sth, $opt) = @_;
    my $cfg = $dbh->{ch};
    my $user_settings = $opt->{settings} || {};
    my @base;
    push @base, ['database', $cfg->{database} // 'default'];

    my $streaming = $opt->{streaming} ? 1 : 0;
    my $raw = $opt->{raw} ? 1 : 0;
    push @base, ['wait_end_of_query', 1] unless $streaming;

    my $enc = _compression_codec($cfg);
    if (exists $user_settings->{enable_http_compression}) {
        my $on = DBD::ClickHouse::Parser::parse_bool($user_settings->{enable_http_compression}, 'enable_http_compression');
        if (!$on) {
            $enc = '';
        }
        elsif (!$enc) {
            $enc = 'gzip';
        }
    }
    if ($enc) {
        push @base, ['enable_http_compression', 1];
    }

    unless ($raw) {
        push @base, ['default_format', $FORMAT_NAME{ $opt->{format} || 'json' } || $RESULT_FORMAT];
        push @base, ['output_format_json_quote_64bit_integers', 1];
        push @base, ['output_format_json_quote_decimals', 1];
        push @base, ['output_format_json_quote_denormals', 1];
    }
    if (defined $cfg->{session_id} && $cfg->{session_id} ne '') {
        push @base, ['session_id', $cfg->{session_id}];
        push @base, ['session_timeout', $cfg->{session_timeout}]
            if defined $cfg->{session_timeout} && $cfg->{session_timeout} ne '';
    }
    my $qid = _query_id_for($opt->{query_id});
    push @base, ['query_id', $qid];

    my @params;
    for my $pair (@base) {
        next if exists $user_settings->{$pair->[0]};
        push @params, $pair;
    }
    for my $k (sort keys %$user_settings) {
        next if !defined $user_settings->{$k};
        push @params, [$k, $user_settings->{$k}];
    }
    my $bind = $opt->{server_params} || {};
    for my $k (sort keys %$bind) {
        push @params, ["param_$k", $bind->{$k}];
    }
    if ($opt->{query_in_url}) {
        push @params, ['query', $opt->{sql}];
    }
    return ($qid, $enc, \@params);
}

sub _apply_response_meta {
    my ($h, $headers, $qid, $internal) = @_;
    my $summary = _parse_summary($headers);
    my $echo = $headers->{'x-clickhouse-query-id'};
    $qid = $echo if defined $echo && $echo ne '';
    my $dbh = _dbh_of($h);
    if ($dbh) {
        $dbh->{ch_display_name} = $headers->{'x-clickhouse-server-display-name'}
            if defined $headers->{'x-clickhouse-server-display-name'};
        $dbh->{ch_timezone} = $headers->{'x-clickhouse-timezone'}
            if defined $headers->{'x-clickhouse-timezone'};
        unless ($internal) {
            $dbh->{ch_summary} = $summary;
            $dbh->{ch_query_id} = $qid;
            $dbh->{ch_exception_name} = undef;
        }
    }
    if ($h && !$h->{ch}) {
        $h->{ch_summary} = $summary;
        $h->{ch_query_id} = $qid;
        $h->{ch_exception_name} = undef;
    }
    return ($summary, $qid);
}

sub _status_is_error {
    my ($status, $headers, $body) = @_;
    return 1 if !$status || $status < 200 || $status >= 300;
    my $code = $headers->{'x-clickhouse-exception-code'};
    return 1 if defined $code && $code =~ /\A[1-9]\d*\z/;
    return 0 if !defined $body;
    my $tag = $headers->{'x-clickhouse-exception-tag'};
    if (defined $tag && $tag ne '') {
        # 0.10: with the per-query tag a binary body cannot fake an error.
        return 1 if index($body, "__exception__\r\n$tag") >= 0;
        my $fmt = $headers->{'x-clickhouse-format'} // '';
        return 0 if $fmt =~ /\ARowBinary/i;
    }
    return 1 if $body =~ /\A(?:\xEF\xBB\xBF)?\s*Code:\s*\d+/ || $body =~ /(?:\A|\n)__exception__/;
    return 0;
}

sub _request {
    my ($h, %opt) = @_;
    my $dbh = $opt{dbh} || _dbh_of($h);
    return _fail($h, -1, 'DBD::ClickHouse: connection is closed', '08003')
        unless $dbh && $dbh->{ch_http};
    my ($qid, $enc, $params) = eval { _request_params($dbh, $h, \%opt) };
    return _fail($h, -3, "DBD::ClickHouse: $@", 'HY000') if $@;

    my $sql = $opt{sql} // '';
    my $body = defined $opt{body} ? $opt{body} : ($opt{query_in_url} ? '' : $sql);
    my $headers = _auth_headers($h, $dbh);
    return if !$headers;

    $h->trace_msg("    ClickHouse SQL: " . _trunc($sql) . "\n", 2) if $h->can('trace_msg');

    my $http = $dbh->{ch_http};
    my %call = (
        body        => $body,
        params      => $params,
        headers     => $headers,
        accept_encoding => $enc,
        body_encoding   => ($opt{body_encoding} || ($opt{gzip_body} ? 'gzip' : '')),
        ($opt{body_cb} ? (body_cb => $opt{body_cb}) : ()),
    );

    if ($opt{streaming}) {
        my $stream = eval { $http->open(%call) };
        return _fail_http($h, $@) if $@;
        my $status = $stream->status;
        my $rh = $stream->headers;
        if (_status_is_error($status, $rh, undef) && ($status < 200 || $status >= 300 || $rh->{'x-clickhouse-exception-code'})) {
            my $err_body = eval { $stream->read_all };
            $err_body = '' if $@;
            eval { $stream->finish };
            return _fail_server($h, $status, $rh, $err_body, $opt{internal});
        }
        my ($summary, $got_id) = _apply_response_meta($h, $rh, $qid, $opt{internal});
        $h->trace_msg("    ClickHouse HTTP $status query_id=$got_id\n", 4) if $h->can('trace_msg');
        return {
            ok => 1, streaming => 1, stream => $stream, summary => $summary,
            query_id => $got_id, status => $status,
            exception_tag => $rh->{'x-clickhouse-exception-tag'},
            timezone => $rh->{'x-clickhouse-timezone'},
        };
    }

    my $res = eval { $http->request(%call) };
    if (my $err = $@) {
        # A body_cb that rejected a row dies with this object; report the
        # row error, not the dropped connection.
        return _fail($h, @{ $err->{fail} }) if ref $err eq 'DBD::ClickHouse::InsertAbort';
        return _fail_http($h, $err);
    }
    my ($summary, $got_id) = _apply_response_meta($h, $res->{headers}, $qid, $opt{internal});
    $h->trace_msg("    ClickHouse HTTP $res->{status} query_id=$got_id\n", 4) if $h->can('trace_msg');
    my $resp_body = $res->{body} // '';
    if (_status_is_error($res->{status}, $res->{headers}, $resp_body)) {
        return _fail_server($h, $res->{status}, $res->{headers}, $resp_body, $opt{internal});
    }
    my $written = $summary->{written_rows};
    $written = DBD::ClickHouse::Types::integer_perl("$written") if defined $written && !DBD::ClickHouse::Types::is_perl_number($written);
    return {
        ok => 1,
        status => $res->{status},
        summary => $summary,
        query_id => $got_id,
        body => $resp_body,
        written_rows => $written || 0,
        exception_tag => $res->{headers}{'x-clickhouse-exception-tag'},
        timezone => $res->{headers}{'x-clickhouse-timezone'},
    };
}

sub _looks_like_result {
    my ($body) = @_;
    return 0 if !defined $body || $body =~ /\A\s*\z/;
    return $body =~ /\A(?:\xEF\xBB\xBF)?\s*\[/;
}

sub _decode_raw_text {
    my ($body) = @_;
    my $text = eval { Encode::decode('UTF-8', $body, Encode::FB_CROAK()) };
    return $@ ? $body : $text;
}

sub decode_tsv_body {
    my ($body) = @_;
    $body = '' if !defined $body;
    return { empty => 1 } if $body eq '';
    my @lines = split /\n/, $body, -1;
    pop @lines if @lines && $lines[-1] eq '';
    return { error => 1, message => 'truncated TabSeparated result', body => $body } if @lines < 2;
    my $names = DBD::ClickHouse::Format::tsv_split(shift @lines);
    my $types = DBD::ClickHouse::Format::tsv_split(shift @lines);
    my @t = map { defined $_ ? "$_" : 'String' } @$types;
    my $infos = [ map { DBD::ClickHouse::Types::type_meta($_)->{info} } @t ];
    my $dec = DBD::ClickHouse::Format::tsv_decoder($infos, {});
    my $raw = $dec ? $dec->(\@lines, undef) : DBD::ClickHouse::Format::tsv_split_lines(\@lines);
    return { names => $names, types => \@t, raw_rows => $raw };
}

sub decode_rowbinary_body {
    my ($body, $opt) = @_;
    $body = '' if !defined $body;
    return { empty => 1 } if $body eq '';
    my $end = length $body;
    my ($hdr, $pos) = eval { DBD::ClickHouse::Format::rowbinary_header(\$body, 0, $end) };
    return { error => 1, message => "bad RowBinary header: $@" } if $@;
    return { error => 1, message => 'truncated RowBinary header' } if !$hdr;
    my $dec = eval { DBD::ClickHouse::Format::rowbinary_decoder($hdr->{types}, $opt) };
    return { error => 1, message => "$@" } if $@;
    return { unsupported => 1, %$hdr } if !$dec;
    my ($rows, $np) = $dec->(\$body, $pos, $end, 1e15, 1, undef);
    return { error => 1, message => 'truncated RowBinary row at byte ' . $np } if $np != $end;
    return { %$hdr, rows => $rows };
}

sub _consume_buffered {
    my ($h, $res, %opt) = @_;
    return if !$res;
    my $body = $res->{body} // '';
    my $fmt = $opt{format} || 'json';
    if (!$opt{raw} && ($fmt eq 'tsv' || $fmt eq 'rowbinary')) {
        if ($body eq '') {
            return _fail($h, -3, 'DBD::ClickHouse: server returned an empty result set header', 'HY000')
                if $opt{expect_result};
            return { %$res, is_result => 0 };
        }
        my $decoded = $fmt eq 'tsv'
            ? decode_tsv_body($body)
            : decode_rowbinary_body($body, $opt{rb_opt});
        return { %$res, is_result => 1, unsupported => 1, names => $decoded->{names}, types => $decoded->{types} }
            if $decoded->{unsupported};
        return _fail($h, -3, 'DBD::ClickHouse: ' . ($decoded->{message} || 'cannot decode result'), 'HY000')
            if $decoded->{error};
        return { %$res, is_result => 1, names => $decoded->{names}, types => $decoded->{types},
                 ($decoded->{rows} ? (rows => $decoded->{rows}) : (raw_rows => $decoded->{raw_rows})) };
    }
    if ($opt{raw}) {
        my $text = _decode_raw_text($body);
        return {
            %$res,
            is_result => 1,
            names => ['raw'],
            types => ['String'],
            rows => [ [$text] ],
        };
    }
    if ($body =~ /\A\s*\z/) {
        if ($opt{expect_result}) {
            return _fail($h, -3, 'DBD::ClickHouse: server returned an empty result set header', 'HY000');
        }
        return { %$res, is_result => 0 };
    }
    if (!_looks_like_result($body)) {
        if ($opt{expect_result}) {
            return _fail_server($h, $res->{status} || 200, {}, $body, $opt{internal});
        }
        return { %$res, is_result => 0 };
    }
    my $decoded = decode_json_compact($body);
    if ($decoded->{error}) {
        my $msg = $decoded->{message} || 'cannot decode ClickHouse result';
        if (defined $decoded->{code}) {
            return _fail_server($h, $res->{status} || 200, {}, $body, $opt{internal});
        }
        return _fail($h, -3, "DBD::ClickHouse: $msg", 'HY000');
    }
    return {
        %$res,
        is_result => 1,
        names => $decoded->{names},
        types => $decoded->{types},
        raw_rows => $decoded->{raw_rows},
    };
}

sub _read_stream_line {
    my ($sth) = @_;
    my $stream = $sth->{ch_stream} or return undef;
    while (1) {
        my $buf = $sth->{ch_linebuf};
        $buf = '' if !defined $buf;
        my $off = $sth->{ch_lineoff} || 0;
        my $nl = index($buf, "\n", $off);
        if ($nl >= 0) {
            my $line = substr($buf, $off, $nl - $off);
            $off = $nl + 1;
            # Drop the consumed prefix in chunks so a long response does not
            # copy the remainder on every row.
            if ($off >= 2 * 1048576) {
                $sth->{ch_linebuf} = substr($buf, $off);
                $sth->{ch_lineoff} = 0;
            }
            else {
                $sth->{ch_lineoff} = $off;
            }
            unless ($sth->{ch_bom_done}) {
                $line =~ s/\A\xEF\xBB\xBF//;
                $sth->{ch_bom_done} = 1;
            }
            return $line;
        }
        if ($off > 0) {
            $buf = substr($buf, $off);
            $off = 0;
            $sth->{ch_lineoff} = 0;
            $sth->{ch_linebuf} = $buf;
        }
        return _fail($sth, -3, 'DBD::ClickHouse: result row exceeded 64MiB', 'HY000')
            if length($buf) > 64 * 1024 * 1024;
        my $chunk = eval { $stream->read_chunk };
        if ($@) {
            $sth->{ch_stream_done} = 1;
            if (DBD::ClickHouse::st::_has_exception_block($sth, $buf)) {
                $chunk = undef;
            }
            else {
                return _fail_http($sth, $@);
            }
        }
        if (!defined $chunk) {
            $sth->{ch_stream_done} = 1;
            $sth->{ch_linebuf} = '';
            $sth->{ch_lineoff} = 0;
            return undef if $buf eq '';
            $buf =~ s/\r?\n\z//;
            unless ($sth->{ch_bom_done}) {
                $buf =~ s/\A\xEF\xBB\xBF//;
                $sth->{ch_bom_done} = 1;
            }
            return $buf;
        }
        $sth->{ch_linebuf} = $buf . $chunk;
        $sth->{ch_lineoff} = 0;
    }
}

sub _stream_exception {
    my ($sth, $first) = @_;
    my $rest = $first;
    my $guard = 0;
    while ($guard++ < 10000) {
        my $line = _read_stream_line($sth);
        last if !defined $line;
        $rest .= "\n" . $line;
        last if $line eq '__exception__' && $rest =~ /__exception__.*__exception__/s;
    }
    $sth->{ch_stream_done} = 1;
    return _fail_server($sth, 200, {}, $rest, $sth->{ch_internal});
}

# -------------------------------------------------------------------------

package DBD::ClickHouse::dr;

our $VERSION = '0.15';
our $imp_data_size = 0;

use strict;
use warnings;

sub connect {
    my ($drh, $dsn, $user, $auth, $attr) = @_;
    ($user, $auth) = $drh->default_user($user, $auth, $attr);
    my $cfg = eval { DBD::ClickHouse::Parser::parse_dsn($dsn) };
    if ($@) {
        my $msg = $@;
        $msg =~ s/\s+\z//;
        return $drh->set_err(-1, "DBD::ClickHouse: $msg", '08001');
    }
    my $dsn_password = delete $cfg->{password};

    my ($outer, $dbh) = DBI::_new_dbh($drh, {
        Name => ($cfg->{database} // 'default') . '@' . $cfg->{host} . ':' . $cfg->{port},
    });
    $dbh->{ch_id} = ++$NEXT_ID;
    $dbh->{ch} = $cfg;
    $dbh->{ch_summary} = {};
    $dbh->{ch_query_id} = undef;
    $dbh->{ch_exception_name} = undef;
    $dbh->{ch_server_version} = undef;
    $dbh->{ch_display_name} = undef;
    $dbh->{ch_timezone} = undef;
    $PASSWORD{$dbh->{ch_id}} = $dsn_password if defined $dsn_password;
    $dbh->{ch_http} = DBD::ClickHouse::HTTP->new(config => $cfg);

    if ($attr && ref $attr eq 'HASH') {
        for my $k (keys %$attr) {
            next unless $k =~ /\Aclickhouse_/;
            $dbh->STORE($k, $attr->{$k});
            if ($dbh->err) {
                my $code  = $dbh->err;
                my $str   = $dbh->errstr;
                my $state = $dbh->state || 'HY000';
                eval { $dbh->{ch_http}->close_socket if $dbh->{ch_http}; };
                DBD::ClickHouse::_forget_password($dbh);
                return $drh->set_err($code, $str, $state);
            }
        }
    }
    if ($cfg->{compression} && $cfg->{compression} eq 'zstd') {
        my $ok = eval { DBD::ClickHouse::HTTP::require_zstd(); 1 };
        if (!$ok) {
            my $err = $@;
            (my $m = ref $err ? $err->message : "$err") =~ s/\s+\z//;
            eval { $dbh->{ch_http}->close_socket if $dbh->{ch_http}; };
            DBD::ClickHouse::_forget_password($dbh);
            return $drh->set_err(-1, "DBD::ClickHouse: $m", '08001');
        }
    }
    if (defined $user && $user ne '') {
        $cfg->{user} = $user;
    }
    if (defined $auth) {
        if ($auth eq '') {
            delete $PASSWORD{$dbh->{ch_id}};
        }
        else {
            $PASSWORD{$dbh->{ch_id}} = $auth;
        }
    }

    my $pong = eval {
        DBD::ClickHouse::_request($dbh,
            dbh => $dbh,
            sql => 'SELECT version()',
            internal => 1,
            expect_result => 1,
        );
    };
    my $boom = $@;
    if ($boom || !$pong) {
        my $code = $dbh->err;
        my $str = $dbh->errstr;
        my $state = $dbh->state;
        if (!$code) {
            $code = -1;
            $str = $boom || 'connect failed';
            $str =~ s/\s+\z//;
            $str = "DBD::ClickHouse: $str" unless $str =~ /\ADBD::ClickHouse:/;
            $state = '08001';
        }
        eval { $dbh->{ch_http}->close_socket if $dbh->{ch_http}; };
        DBD::ClickHouse::_forget_password($dbh);
        return $drh->set_err($code, $str, $state || '08001');
    }
    my $decoded = eval { DBD::ClickHouse::_consume_buffered($dbh, $pong, expect_result => 1, internal => 1) };
    if ($@ || !$decoded || !$decoded->{is_result}) {
        my $str = $dbh->errstr || $@ || 'connect failed while reading version()';
        my $code = $dbh->err || -1;
        my $state = $dbh->state || '08001';
        eval { $dbh->{ch_http}->close_socket if $dbh->{ch_http}; };
        DBD::ClickHouse::_forget_password($dbh);
        return $drh->set_err($code, $str, $state);
    }
    my $types = $decoded->{types};
    my $raw = $decoded->{raw_rows}[0][0];
    my $info = DBD::ClickHouse::Types::parse_type($types->[0] || 'String');
    my $ver = DBD::ClickHouse::Types::coerce($raw, $info, { nested => 'perl' });
    $dbh->{ch_server_version} = $ver;
    $dbh->STORE('Active', 1);
    return $outer;
}

sub data_sources {
    my ($drh, $attr) = @_;
    $attr ||= {};
    my @bits;
    my $host = $attr->{host} // $attr->{clickhouse_host};
    my $port = $attr->{port} // $attr->{clickhouse_port};
    my $ssl  = $attr->{ssl}  // $attr->{clickhouse_ssl};
    push @bits, "host=$host" if defined $host && $host ne '';
    push @bits, "port=$port" if defined $port && $port ne '';
    push @bits, 'ssl=1' if $ssl;
    my $user = $attr->{user} // $attr->{clickhouse_user};
    my $pass = $attr->{password} // $attr->{clickhouse_password};
    my $dsn = 'dbi:ClickHouse:' . join(';', @bits);
    my $dbh = eval {
        DBI->connect($dsn, $user, $pass, { RaiseError => 0, PrintError => 0, PrintWarn => 0 });
    };
    return () if !$dbh;
    my @sources = eval { $dbh->data_sources };
    eval { $dbh->disconnect };
    return () if $@ && !@sources;
    return @sources;
}

sub disconnect_all {
    # Driver handles do not own sockets. Database handles close their own.
    return 1;
}

# -------------------------------------------------------------------------

package DBD::ClickHouse::db;

our $VERSION = '0.15';
our $imp_data_size = 0;

use strict;
use warnings;
use Carp qw(carp croak);

my %RW = (
    clickhouse_database           => ['database', 'str'],
    clickhouse_host               => ['host', 'str', 1],
    clickhouse_port               => ['port', 'port', 1],
    clickhouse_user               => ['user', 'str'],
    clickhouse_compression        => ['compression', 'compression'],
    clickhouse_connect_timeout    => ['connect_timeout', 'uint'],
    clickhouse_read_timeout       => ['read_timeout', 'uint'],
    clickhouse_write_timeout      => ['write_timeout', 'uint'],
    clickhouse_session_id         => ['session_id', 'str_undef'],
    clickhouse_session_timeout    => ['session_timeout', 'uint_undef'],
    clickhouse_bind_mode          => ['bind_mode', 'bind'],
    clickhouse_streaming          => ['streaming', 'bool'],
    clickhouse_nested             => ['nested', 'nested'],
    clickhouse_utf8               => ['utf8', 'utf8'],
    clickhouse_auto_reconnect     => ['auto_reconnect', 'bool'],
    clickhouse_batch_size         => ['batch_size', 'uint'],
    clickhouse_insert_chunk       => ['insert_chunk', 'uint'],
    clickhouse_keep_fixed_padding => ['keep_fixed_padding', 'bool'],
    clickhouse_ssl                => ['ssl', 'bool', 1],
    clickhouse_ssl_verify         => ['ssl_verify', 'bool', 1],
    clickhouse_ssl_ca_file        => ['ssl_ca_file', 'str_undef', 1],
    clickhouse_ssl_ca_path        => ['ssl_ca_path', 'str_undef', 1],
    clickhouse_ssl_cert           => ['ssl_cert', 'str_undef', 1],
    clickhouse_ssl_key            => ['ssl_key', 'str_undef', 1],
    clickhouse_ssl_hostname       => ['ssl_hostname', 'str_undef', 1],
    clickhouse_format             => ['format', 'format'],
    clickhouse_epoch_dates        => ['epoch_dates', 'bool'],
    clickhouse_insert_format      => ['insert_format', 'insert_format'],
    clickhouse_insert_rows_per_request => ['insert_rows_per_request', 'uint'],
);

my %RO = map { $_ => 1 } qw(
    clickhouse_server_version
    clickhouse_server_info
    clickhouse_summary
    clickhouse_query_id
    clickhouse_exception_name
);

sub _store_cfg {
    my ($dbh, $key, $value) = @_;
    my $spec = $RW{$key} or do {
        carp "DBD::ClickHouse: unknown attribute $key ignored";
        return 1;
    };
    my ($slot, $kind, $reconnect) = @$spec;
    my $cfg = $dbh->{ch};
    if ($kind eq 'bool') {
        $value = eval { DBD::ClickHouse::Parser::parse_bool($value, $key) };
        return DBD::ClickHouse::_fail($dbh, -1, "DBD::ClickHouse: $@", 'HY000') if $@;
    }
    elsif ($kind eq 'compression') {
        $value = eval { DBD::ClickHouse::Parser::parse_compression($value, $key) };
        if ($@) {
            (my $m = $@) =~ s/\s+\z//;
            return DBD::ClickHouse::_fail($dbh, -1, "DBD::ClickHouse: $m", 'HY000');
        }
        if ($value eq 'zstd') {
            my $ok = eval { DBD::ClickHouse::HTTP::require_zstd(); 1 };
            if (!$ok) {
                my $err = $@;
                (my $m = ref $err ? $err->message : "$err") =~ s/\s+\z//;
                return DBD::ClickHouse::_fail($dbh, -1, "DBD::ClickHouse: $m", 'HY000');
            }
        }
    }
    elsif ($kind eq 'uint' || $kind eq 'port') {
        return DBD::ClickHouse::_fail($dbh, -1, "DBD::ClickHouse: $key must be a non-negative integer", 'HY000')
            if !defined $value || $value !~ /\A\d+\z/;
        $value += 0;
        return DBD::ClickHouse::_fail($dbh, -1, 'DBD::ClickHouse: port must be between 1 and 65535', 'HY000')
            if $kind eq 'port' && ($value < 1 || $value > 65535);
    }
    elsif ($kind eq 'uint_undef') {
        if (!defined $value || $value eq '') {
            $value = undef;
        }
        else {
            return DBD::ClickHouse::_fail($dbh, -1, "DBD::ClickHouse: $key must be a non-negative integer", 'HY000')
                if $value !~ /\A\d+\z/;
            $value += 0;
        }
    }
    elsif ($kind eq 'bind') {
        return DBD::ClickHouse::_fail($dbh, -1, 'DBD::ClickHouse: clickhouse_bind_mode must be client or server', 'HY000')
            if !defined $value || $value !~ /\A(?:client|server)\z/i;
        $value = lc $value;
    }
    elsif ($kind eq 'nested') {
        return DBD::ClickHouse::_fail($dbh, -1, 'DBD::ClickHouse: clickhouse_nested must be perl, json, or text', 'HY000')
            if !defined $value || $value !~ /\A(?:perl|json|text)\z/i;
        $value = lc $value;
    }
    elsif ($kind eq 'utf8') {
        $value = eval { DBD::ClickHouse::Parser::parse_bool($value, $key) };
        return DBD::ClickHouse::_fail($dbh, -1, "DBD::ClickHouse: $@", 'HY000') if $@;
        if (!$value && !$dbh->{ch_utf8_warned}) {
            $dbh->{ch_utf8_warned} = 1;
            carp 'DBD::ClickHouse: clickhouse_utf8 cannot be disabled; HTTP JSON results are Unicode strings';
        }
        $value = 1;
    }
    elsif ($kind eq 'format' || $kind eq 'insert_format') {
        $value = eval { $kind eq 'format'
            ? DBD::ClickHouse::Parser::parse_format($value)
            : DBD::ClickHouse::Parser::parse_insert_format($value) };
        if ($@) { (my $m = $@) =~ s/\s+\z//; return DBD::ClickHouse::_fail($dbh, -1, "DBD::ClickHouse: $key: $m", 'HY000'); }
    }
    elsif ($kind eq 'str_undef') {
        $value = undef if defined $value && $value eq '';
    }
    $cfg->{$slot} = $value;
    $dbh->{ch_http}->close_socket if $reconnect && $dbh->{ch_http};
    if ($slot eq 'database') {
        my $name = ($value // 'default') . '@' . $cfg->{host} . ':' . $cfg->{port};
        $dbh->SUPER::STORE('Name', $name);
    }
    return 1;
}

sub STORE {
    my ($dbh, $key, $value) = @_;
    if ($key eq 'AutoCommit') {
        my $off = !defined $value || $value eq '' || "$value" eq '0';
        if ($off) {
            croak 'DBD::ClickHouse: ClickHouse does not support transactions; AutoCommit cannot be disabled';
        }
        return $dbh->SUPER::STORE($key, -901);
    }
    if ($key eq 'clickhouse_password') {
        if (!defined $value || $value eq '') {
            delete $PASSWORD{$dbh->{ch_id}};
        }
        else {
            return DBD::ClickHouse::_fail($dbh, -1, 'DBD::ClickHouse: password contains a carriage return or line feed', '08001')
                if $value =~ /[\r\n]/;
            $PASSWORD{$dbh->{ch_id}} = $value;
        }
        return 1;
    }
    if ($key eq 'clickhouse_settings') {
        my $copy = eval { DBD::ClickHouse::_validate_settings($value) };
        return DBD::ClickHouse::_fail($dbh, -1, "DBD::ClickHouse: $@", 'HY000') if $@;
        $dbh->{ch}{settings} = { %$copy };
        return 1;
    }
    if ($RO{$key}) {
        carp "DBD::ClickHouse: $key is read-only";
        return 1;
    }
    if ($key =~ /\Aclickhouse_/) {
        return _store_cfg($dbh, $key, $value);
    }
    return $dbh->SUPER::STORE($key, $value);
}

sub FETCH {
    my ($dbh, $key) = @_;
    return $dbh->{ch}{database} if $key eq 'clickhouse_database';
    return $dbh->{ch}{host} if $key eq 'clickhouse_host';
    return $dbh->{ch}{port} if $key eq 'clickhouse_port';
    return $dbh->{ch}{user} if $key eq 'clickhouse_user';
    return undef if $key eq 'clickhouse_password';
    if ($key eq 'clickhouse_compression') {
        if ($dbh->{ch}{compression} && $dbh->{ch}{compression} eq 'zstd') {
            return 'zstd';
        }
        return $dbh->{ch}{compression} ? 1 : 0;
    }
    return $dbh->{ch}{connect_timeout} if $key eq 'clickhouse_connect_timeout';
    return $dbh->{ch}{read_timeout} if $key eq 'clickhouse_read_timeout';
    return $dbh->{ch}{write_timeout} if $key eq 'clickhouse_write_timeout';
    return $dbh->{ch}{session_id} if $key eq 'clickhouse_session_id';
    return $dbh->{ch}{session_timeout} if $key eq 'clickhouse_session_timeout';
    return $dbh->{ch}{bind_mode} if $key eq 'clickhouse_bind_mode';
    return $dbh->{ch}{streaming} ? 1 : 0 if $key eq 'clickhouse_streaming';
    return $dbh->{ch}{nested} if $key eq 'clickhouse_nested';
    return 1 if $key eq 'clickhouse_utf8';
    return $dbh->{ch}{auto_reconnect} ? 1 : 0 if $key eq 'clickhouse_auto_reconnect';
    return $dbh->{ch}{batch_size} if $key eq 'clickhouse_batch_size';
    return $dbh->{ch}{insert_chunk} if $key eq 'clickhouse_insert_chunk';
    return $dbh->{ch}{keep_fixed_padding} ? 1 : 0 if $key eq 'clickhouse_keep_fixed_padding';
    return $dbh->{ch}{ssl} ? 1 : 0 if $key eq 'clickhouse_ssl';
    return $dbh->{ch}{ssl_verify} ? 1 : 0 if $key eq 'clickhouse_ssl_verify';
    return $dbh->{ch}{ssl_ca_file} if $key eq 'clickhouse_ssl_ca_file';
    return $dbh->{ch}{ssl_ca_path} if $key eq 'clickhouse_ssl_ca_path';
    return $dbh->{ch}{ssl_cert} if $key eq 'clickhouse_ssl_cert';
    return $dbh->{ch}{ssl_key} if $key eq 'clickhouse_ssl_key';
    return $dbh->{ch}{ssl_hostname} if $key eq 'clickhouse_ssl_hostname';
    return $dbh->{ch}{format} // 'auto' if $key eq 'clickhouse_format';
    return $dbh->{ch}{epoch_dates} ? 1 : 0 if $key eq 'clickhouse_epoch_dates';
    return $dbh->{ch}{insert_format} // 'tsv' if $key eq 'clickhouse_insert_format';
    return $dbh->{ch}{insert_rows_per_request} || 0 if $key eq 'clickhouse_insert_rows_per_request';
    return { %{ $dbh->{ch}{settings} || {} } } if $key eq 'clickhouse_settings';
    return $dbh->{ch_server_version} if $key eq 'clickhouse_server_version';
    return {
        version      => $dbh->{ch_server_version},
        display_name => $dbh->{ch_display_name},
        timezone     => $dbh->{ch_timezone},
        protocol     => 'http',
    } if $key eq 'clickhouse_server_info';
    return $dbh->{ch_summary} if $key eq 'clickhouse_summary';
    return $dbh->{ch_query_id} if $key eq 'clickhouse_query_id';
    return $dbh->{ch_exception_name} if $key eq 'clickhouse_exception_name';
    if ($key =~ /\Aclickhouse_/) {
        return undef;
    }
    return $dbh->SUPER::FETCH($key);
}

sub prepare {
    my ($dbh, $statement, $attr) = @_;
    my ($outer, $sth) = _prepare_pair($dbh, $statement, $attr);
    return $outer;
}

sub _prepare_pair {
    my ($dbh, $statement, $attr) = @_;
    $statement = '' if !defined $statement;
    if ($statement =~ /\A\s*\z/) {
        $dbh->set_err(-3, 'DBD::ClickHouse: empty SQL statement', '42000');
        return;
    }
    my $scan = DBD::ClickHouse::Parser::scan_statement($statement);
    my ($outer, $sth) = DBI::_new_sth($dbh, { Statement => $statement });
    $sth->{ch_sql} = $statement;
    $sth->{ch_scan} = $scan;
    $sth->{ch_bind} = [];
    $sth->{ch_bound} = [];
    $sth->{ch_bind_attr} = [];
    $sth->{ch_settings} = {};
    $sth->{ch_streaming} = $dbh->{ch}{streaming} ? 1 : 0;
    $sth->{ch_raw} = 0;
    $sth->{ch_nested} = $dbh->{ch}{nested};
    $sth->{ch_keep_fixed} = $dbh->{ch}{keep_fixed_padding} ? 1 : 0;
    $sth->{ch_batch_size} = $dbh->{ch}{batch_size} || 1000;
    $sth->{ch_format} = $dbh->{ch}{format} || 'auto';
    $sth->{ch_epoch_dates} = $dbh->{ch}{epoch_dates} ? 1 : 0;
    $sth->{ch_rows_fetched} = 0;
    $sth->{ch_batch} = DBD::ClickHouse::Parser::parse_insert_values($statement);
    $sth->{ch_executed} = 0;
    $outer->STORE('NUM_OF_PARAMS' => $scan->{params});
    $outer->STORE('NUM_OF_FIELDS' => 0);
    if ($attr && ref $attr eq 'HASH') {
        for my $k (keys %$attr) {
            next unless $k =~ /\Aclickhouse_/;
            $sth->STORE($k, $attr->{$k});
        }
    }
    return ($outer, $sth);
}

sub ping {
    my ($dbh) = @_;
    return 0 unless $dbh->FETCH('Active');
    my $re = $dbh->FETCH('RaiseError');
    my $pe = $dbh->FETCH('PrintError');
    my $pw = $dbh->FETCH('PrintWarn');
    $dbh->STORE('RaiseError', 0);
    $dbh->STORE('PrintError', 0);
    $dbh->STORE('PrintWarn', 0);
    my ($outer, $sth) = _prepare_pair($dbh, 'SELECT 1', { clickhouse_streaming => 0 });
    my $ok = 0;
    if ($sth) {
        $sth->{ch_internal} = 1;
        $ok = eval { $outer->execute };
        eval { $outer->finish };
    }
    $dbh->STORE('RaiseError', $re) if defined $re;
    $dbh->STORE('PrintError', $pe) if defined $pe;
    $dbh->STORE('PrintWarn', $pw) if defined $pw;
    return $ok ? 1 : 0;
}

sub disconnect {
    my ($dbh) = @_;
    my $kids = $dbh->{ChildHandles} || [];
    for my $kid (@$kids) {
        next unless $kid;
        eval { $kid->finish if $kid->FETCH('Active'); };
    }
    eval { $dbh->{ch_http}->close_socket if $dbh->{ch_http}; };
    DBD::ClickHouse::_forget_password($dbh);
    $dbh->STORE('Active', 0);
    return 1;
}

sub DESTROY {
    my ($dbh) = @_;
    return if ${^GLOBAL_PHASE} && ${^GLOBAL_PHASE} eq 'DESTRUCT';
    return if eval { $dbh->FETCH('InactiveDestroy') };
    eval { $dbh->disconnect if $dbh->FETCH('Active'); };
}

sub commit {
    my ($dbh) = @_;
    if ($dbh->FETCH('AutoCommit')) {
        carp 'commit ineffective while AutoCommit is on' if _warn_on($dbh);
        return 1;
    }
    return 1;
}

sub rollback {
    my ($dbh) = @_;
    if ($dbh->FETCH('AutoCommit')) {
        carp 'rollback ineffective while AutoCommit is on' if _warn_on($dbh);
        return 0;
    }
    return 0;
}

sub _warn_on {
    my ($h) = @_;
    my $pw = eval { $h->FETCH('PrintWarn') };
    return $pw if defined $pw;
    my $w = eval { $h->FETCH('Warn') };
    return defined $w ? $w : 1;
}

sub last_insert_id {
    return undef;
}

sub quote {
    my ($dbh, $value, $type) = @_;
    my $lit = eval { DBD::ClickHouse::Types::sql_literal($value, $type) };
    return $lit if defined $lit;
    return DBD::ClickHouse::_fail($dbh, -3, "DBD::ClickHouse: $@", 'HY000');
}

sub quote_identifier {
    my ($dbh, @id) = @_;
    pop @id if @id && ref $id[-1] eq 'HASH';
    my @parts;
    for my $part (@id) {
        next if !defined $part;
        push @parts, DBD::ClickHouse::Parser::quote_ident($part);
    }
    return join '.', @parts;
}

sub get_info {
    my ($dbh, $type) = @_;
    return undef if !defined $type;
    my $ch = $dbh->{ch};
    my %info = (
        2   => 'dbi:ClickHouse:database=' . ($ch->{database} // 'default')
             . ';host=' . $ch->{host} . ';port=' . $ch->{port},
        6   => 'DBD::ClickHouse',
        7   => $DBD::ClickHouse::VERSION,
        13  => $ch->{host},
        14  => '\\',
        16  => $ch->{database},
        17  => 'ClickHouse',
        18  => $dbh->{ch_server_version},
        25  => 'N',
        28  => 3,     # SQL_IC_SENSITIVE
        29  => '`',
        30  => 256,
        32  => 0,
        34  => 256,
        35  => 256,
        39  => '',
        41  => '.',
        42  => 'database',
        45  => 'table',
        46  => 0,     # SQL_TC_NONE
        72  => 0,
        93  => 3,
        114 => 1,     # SQL_CL_START
    );
    return $info{$type + 0} if exists $info{$type + 0} && $type =~ /\A-?\d+\z/;
    return undef;
}

sub type_info_all {
    my ($dbh) = @_;
    return _type_info_table();
}

sub _type_info_table {
    my $V = DBD::ClickHouse::Types::sql_varchar();
    my $C = DBD::ClickHouse::Types::sql_char();
    my $I = DBD::ClickHouse::Types::sql_integer();
    my $SI = DBD::ClickHouse::Types::sql_smallint();
    my $TI = DBD::ClickHouse::Types::sql_tinyint();
    my $BI = DBD::ClickHouse::Types::sql_bigint();
    my $R = DBD::ClickHouse::Types::sql_real();
    my $D = DBD::ClickHouse::Types::sql_double();
    my $DEC = DBD::ClickHouse::Types::sql_decimal();
    my $NUM = DBD::ClickHouse::Types::sql_numeric();
    my $DATE = DBD::ClickHouse::Types::sql_date();
    my $TDATE = DBD::ClickHouse::Types::sql_type_date();
    my $TS = DBD::ClickHouse::Types::sql_timestamp();
    my $TTS = DBD::ClickHouse::Types::sql_type_ts();
    my $B = DBD::ClickHouse::Types::sql_boolean();
    my $G = DBD::ClickHouse::Types::sql_guid();
    my $A = DBD::ClickHouse::Types::sql_array();
    my @cols = qw(
        TYPE_NAME DATA_TYPE COLUMN_SIZE LITERAL_PREFIX LITERAL_SUFFIX
        CREATE_PARAMS NULLABLE CASE_SENSITIVE SEARCHABLE UNSIGNED_ATTRIBUTE
        FIXED_PREC_SCALE AUTO_UNIQUE_VALUE LOCAL_TYPE_NAME MINIMUM_SCALE MAXIMUM_SCALE
    );
    my %idx;
    $idx{$cols[$_]} = $_ for 0 .. $#cols;
    my $row = sub {
        my ($name, $code, $size, $pre, $suf, $params, $cs, $uns, $fixed, $min, $max) = @_;
        return [
            $name, $code, $size, $pre, $suf, $params,
            1, $cs, 3, $uns, $fixed, 0, $name, $min, $max,
        ];
    };
    return [
        \%idx,
        $row->('String',    $V,  undef, "'", "'", undef, 1, 0, 0, undef, undef),
        $row->('FixedString', $C, undef, "'", "'", 'length', 1, 0, 0, undef, undef),
        $row->('Int8',      $TI, 3, '', '', undef, 0, 0, 0, 0, 0),
        $row->('Int16',     $SI, 5, '', '', undef, 0, 0, 0, 0, 0),
        $row->('Int32',     $I,  10, '', '', undef, 0, 0, 0, 0, 0),
        $row->('Int64',     $BI, 19, '', '', undef, 0, 0, 0, 0, 0),
        $row->('UInt8',     $TI, 3, '', '', undef, 0, 1, 0, 0, 0),
        $row->('UInt16',    $SI, 5, '', '', undef, 0, 1, 0, 0, 0),
        $row->('UInt32',    $I,  10, '', '', undef, 0, 1, 0, 0, 0),
        $row->('UInt64',    $BI, 20, '', '', undef, 0, 1, 0, 0, 0),
        $row->('Int128',    $NUM, 39, '', '', undef, 0, 0, 0, 0, 0),
        $row->('UInt128',   $NUM, 39, '', '', undef, 0, 1, 0, 0, 0),
        $row->('Int256',    $NUM, 78, '', '', undef, 0, 0, 0, 0, 0),
        $row->('Float32',   $R,  7, '', '', undef, 0, 0, 0, undef, undef),
        $row->('Float64',   $D,  17, '', '', undef, 0, 0, 0, undef, undef),
        $row->('Decimal',   $DEC, 76, '', '', 'precision,scale', 0, 0, 1, 0, 76),
        $row->('Bool',      $B,  1, '', '', undef, 0, 0, 0, 0, 0),
        $row->('Date',      $DATE, 10, "'", "'", undef, 0, 0, 0, 0, 0),
        $row->('Date',      $TDATE, 10, "'", "'", undef, 0, 0, 0, 0, 0),
        $row->('DateTime',  $TS, 19, "'", "'", undef, 0, 0, 0, 0, 0),
        $row->('DateTime',  $TTS, 19, "'", "'", undef, 0, 0, 0, 0, 0),
        $row->('DateTime64', $TS, 29, "'", "'", 'precision', 0, 0, 0, 0, 9),
        $row->('UUID',      $G,  36, "'", "'", undef, 0, 0, 0, undef, undef),
        $row->('Array',     $A,  undef, undef, undef, 'element type', 0, 0, 0, undef, undef),
    ];
}

sub table_info {
    my ($dbh, $catalog, $schema, $table, $type) = @_;
    my @names = qw(TABLE_CAT TABLE_SCHEM TABLE_NAME TABLE_TYPE REMARKS);
    my $vc = DBD::ClickHouse::Types::sql_varchar();
    my @types = ($vc) x 5;
    my @null = (1, 1, 1, 1, 1);

    if (defined $catalog && $catalog eq '%' && defined $schema && $schema eq '' && defined $table && $table eq '') {
        my $rows = _internal_rows($dbh, 'SELECT name FROM system.databases ORDER BY name') or return;
        my @out = map { [ $_->[0], undef, undef, undef, undef ] } @$rows;
        return _active_meta($dbh, 'table_info catalogs', \@names, \@types, \@out, \@null);
    }
    if (defined $schema && $schema eq '%' && defined $catalog && $catalog eq '' && defined $table && $table eq '') {
        return _active_meta($dbh, 'table_info schemas', \@names, \@types, [], \@null);
    }
    if (defined $type && $type eq '%' && defined $catalog && $catalog eq '' && defined $schema && $schema eq '' && defined $table && $table eq '') {
        my @out = map { [ undef, undef, undef, $_, undef ] } ('TABLE', 'VIEW', 'SYSTEM TABLE');
        return _active_meta($dbh, 'table_info types', \@names, \@types, \@out, \@null);
    }
    if (defined $schema && $schema ne '' && $schema ne '%') {
        return _active_meta($dbh, 'table_info', \@names, \@types, [], \@null);
    }

    my $sql = 'SELECT database, name, engine, comment FROM system.tables WHERE 1'
        . _like_sql('database', $catalog)
        . _like_sql('name', $table)
        . ' ORDER BY database, name';
    my $rows = _internal_rows($dbh, $sql) or return;
    my $want = _type_filter($type);
    my @out;
    for my $r (@$rows) {
        my $tt = _engine_type($r->[2], $r->[0]);
        next if $want && !$want->{uc $tt};
        push @out, [ $r->[0], undef, $r->[1], $tt, (defined $r->[3] && $r->[3] ne '') ? $r->[3] : undef ];
    }
    return _active_meta($dbh, 'table_info', \@names, \@types, \@out, \@null);
}

sub column_info {
    my ($dbh, $catalog, $schema, $table, $column) = @_;
    my @names = qw(
        TABLE_CAT TABLE_SCHEM TABLE_NAME COLUMN_NAME DATA_TYPE TYPE_NAME
        COLUMN_SIZE BUFFER_LENGTH DECIMAL_DIGITS NUM_PREC_RADIX NULLABLE
        REMARKS COLUMN_DEF SQL_DATA_TYPE SQL_DATETIME_SUB CHAR_OCTET_LENGTH
        ORDINAL_POSITION IS_NULLABLE
    );
    my $vc = DBD::ClickHouse::Types::sql_varchar();
    my $ii = DBD::ClickHouse::Types::sql_integer();
    my $si = DBD::ClickHouse::Types::sql_smallint();
    my @types = (
        $vc, $vc, $vc, $vc, $si, $vc,
        $ii, $ii, $si, $si, $si,
        $vc, $vc, $si, $si, $ii,
        $ii, $vc,
    );
    my @null = (1) x @names;
    if (defined $schema && $schema ne '' && $schema ne '%') {
        return _active_meta($dbh, 'column_info', \@names, \@types, [], \@null);
    }
    my $sql = 'SELECT database, `table`, name, type, position, comment,'
        . ' default_expression, numeric_precision, numeric_scale,'
        . ' datetime_precision, character_octet_length'
        . ' FROM system.columns WHERE 1'
        . _like_sql('database', $catalog)
        . _like_sql('`table`', $table)
        . _like_sql('name', $column)
        . ' ORDER BY database, `table`, position';
    my $rows = _internal_rows($dbh, $sql) or return;
    my @out;
    for my $r (@$rows) {
        my $meta = DBD::ClickHouse::Types::type_meta($r->[3]);
        my $size = $meta->{precision};
        $size = $r->[10] if !defined $size && defined $r->[10];
        my $digits = $meta->{scale};
        $digits = $r->[9] if !defined $digits && defined $r->[9] && $r->[9] ne '';
        my $radix = $meta->{is_num} ? 10 : undef;
        my $nullable = $meta->{nullable} ? 1 : 0;
        my $def = (defined $r->[6] && $r->[6] ne '') ? $r->[6] : undef;
        my $remarks = (defined $r->[5] && $r->[5] ne '') ? $r->[5] : undef;
        push @out, [
            $r->[0], undef, $r->[1], $r->[2], $meta->{type_code}, $r->[3],
            $size, undef, $digits, $radix, $nullable,
            $remarks, $def, $meta->{type_code}, undef, $r->[10],
            $r->[4], $nullable ? 'YES' : 'NO',
        ];
    }
    return _active_meta($dbh, 'column_info', \@names, \@types, \@out, \@null);
}

sub primary_key_info {
    my ($dbh, $catalog, $schema, $table) = @_;
    my @names = qw(TABLE_CAT TABLE_SCHEM TABLE_NAME COLUMN_NAME KEY_SEQ PK_NAME);
    my $vc = DBD::ClickHouse::Types::sql_varchar();
    my $si = DBD::ClickHouse::Types::sql_smallint();
    my @types = ($vc, $vc, $vc, $vc, $si, $vc);
    my @null = (1, 1, 1, 1, 0, 1);
    if (defined $schema && $schema ne '' && $schema ne '%') {
        return _active_meta($dbh, 'primary_key_info', \@names, \@types, [], \@null);
    }
    my $sql = "SELECT database, name, primary_key FROM system.tables WHERE primary_key != ''";
    $sql .= ' AND database = ' . DBD::ClickHouse::Types::sql_string($catalog) if defined $catalog && $catalog ne '' && $catalog ne '%';
    $sql .= ' AND name = ' . DBD::ClickHouse::Types::sql_string($table) if defined $table && $table ne '';
    $sql .= ' ORDER BY database, name';
    my $rows = _internal_rows($dbh, $sql) or return;
    my @out;
    for my $r (@$rows) {
        my @cols = _split_pk($r->[2]);
        my $seq = 1;
        for my $col (@cols) {
            push @out, [ $r->[0], undef, $r->[1], $col, $seq++, 'PRIMARY' ];
        }
    }
    return _active_meta($dbh, 'primary_key_info', \@names, \@types, \@out, \@null);
}

sub foreign_key_info {
    my ($dbh) = @_;
    my @names = qw(
        PKTABLE_CAT PKTABLE_SCHEM PKTABLE_NAME PKCOLUMN_NAME
        FKTABLE_CAT FKTABLE_SCHEM FKTABLE_NAME FKCOLUMN_NAME
        KEY_SEQ UPDATE_RULE DELETE_RULE FK_NAME PK_NAME DEFERRABILITY
    );
    my $vc = DBD::ClickHouse::Types::sql_varchar();
    my $si = DBD::ClickHouse::Types::sql_smallint();
    my @types = (($vc) x 8, $si, $si, $si, $vc, $vc, $si);
    my @null = (1) x @names;
    return _active_meta($dbh, 'foreign_key_info', \@names, \@types, [], \@null);
}

sub data_sources {
    my ($dbh) = @_;
    my $saved_s = $dbh->{ch_summary};
    my $saved_q = $dbh->{ch_query_id};
    my $rows = _internal_rows($dbh, 'SELECT name FROM system.databases ORDER BY name');
    $dbh->{ch_summary} = $saved_s;
    $dbh->{ch_query_id} = $saved_q;
    return if !$rows;
    my $ch = $dbh->{ch};
    my @out;
    for my $r (@$rows) {
        my $name = $r->[0];
        next if !defined $name || $name =~ /[;\r\n]/;
        push @out, 'dbi:ClickHouse:database=' . $name . ';host=' . $ch->{host} . ';port=' . $ch->{port}
            . ($ch->{ssl} ? ';ssl=1' : '');
    }
    return @out;
}

sub clickhouse_reset_connection {
    my ($dbh) = @_;
    $dbh->{ch_http}->close_socket if $dbh->{ch_http};
    return 1;
}

sub clickhouse_insert {
    my ($dbh, $table, $columns, $data, $attr) = @_;
    $attr ||= {};
    return DBD::ClickHouse::_fail($dbh, -3, 'DBD::ClickHouse: clickhouse_insert requires a table name', '42000')
        if !defined $table || (ref $table ne 'ARRAY' && $table eq '');
    return DBD::ClickHouse::_fail($dbh, -3, 'DBD::ClickHouse: columns must be an array reference', '42000')
        if ref $columns ne 'ARRAY';
    my $types = $attr->{types};
    if (defined $types) {
        return DBD::ClickHouse::_fail($dbh, -3, 'DBD::ClickHouse: types must be an array reference aligned with columns', '42000')
            if ref $types ne 'ARRAY' || @$types != @$columns;
        for my $t (@$types) {
            my $ok = eval { DBD::ClickHouse::Types::assert_type($t); 1 };
            return DBD::ClickHouse::_fail($dbh, -3, "DBD::ClickHouse: $@", '42000') if !$ok;
        }
    }
    for my $col (@$columns) {
        return DBD::ClickHouse::_fail($dbh, -3, 'DBD::ClickHouse: column names must be defined', '42000')
            if !defined $col || $col eq '';
    }
    my $chunk_n = $attr->{clickhouse_insert_chunk} || $dbh->{ch}{insert_chunk} || 100000;
    $chunk_n = 100000 if $chunk_n < 1;
    my $fetch;
    if (ref $data eq 'CODE') {
        $fetch = $data;
    }
    elsif (ref $data eq 'ARRAY') {
        my $i = 0;
        $fetch = sub {
            return if $i > $#$data;
            return $data->[$i++];
        };
    }
    else {
        return DBD::ClickHouse::_fail($dbh, -3, 'DBD::ClickHouse: data must be an array of rows or a coderef', '42000');
    }
    my $ifmt = $attr->{clickhouse_insert_format} // $dbh->{ch}{insert_format} // 'tsv';
    $ifmt = eval { DBD::ClickHouse::Parser::parse_insert_format($ifmt) };
    return DBD::ClickHouse::_fail($dbh, -3, "DBD::ClickHouse: $@", '42000') if !$ifmt;
    if ($ifmt eq 'legacy') {
        return _insert_legacy($dbh, $table, $columns, $types, $fetch, $chunk_n, $attr);
    }
    return _insert_tsv($dbh, $table, $columns, $types, $fetch, $chunk_n, $attr);
}

# 0.10 default: TabSeparated, one streamed (chunked) request per call, or
# one per clickhouse_insert_rows_per_request rows when that is set.
sub _insert_tsv {
    my ($dbh, $table, $columns, $types, $fetch, $chunk_n, $attr) = @_;
    my $per_req = $attr->{clickhouse_insert_rows_per_request} // $dbh->{ch}{insert_rows_per_request} // 0;
    return DBD::ClickHouse::_fail($dbh, -3, 'DBD::ClickHouse: clickhouse_insert_rows_per_request must be a non-negative integer', '42000')
        if $per_req !~ /\A\d+\z/;
    my $cols = $columns;
    my $first = $fetch->();
    return '0E0' if !defined $first;
    my $hash_rows = 0;
    if (!@$cols) {
        return DBD::ClickHouse::_fail($dbh, -3,
            'DBD::ClickHouse: pass column names, or hashref rows when the column list is empty', '42000')
            if ref $first ne 'HASH';
        $cols = [ sort keys %$first ];
        $hash_rows = 1;
    }
    my $infos = $types ? [ map { DBD::ClickHouse::Types::parse_type($_) } @$types ] : undef;
    my $ncol = @$cols;
    my $sql = _insert_prefix($table, $cols, 'TabSeparated');
    my $settings = { %{ $dbh->{ch}{settings} || {} } };
    if ($attr->{clickhouse_settings}) {
        my $extra = eval { DBD::ClickHouse::_validate_settings($attr->{clickhouse_settings}) };
        return DBD::ClickHouse::_fail($dbh, -3, "DBD::ClickHouse: $@", 'HY000') if $@;
        $settings->{$_} = $extra->{$_} for keys %$extra;
    }
    my $abort = sub { die bless { fail => [ -3, "DBD::ClickHouse: $_[0]", $_[1] || '42000' ] }, 'DBD::ClickHouse::InsertAbort' };
    my $pending = $first;
    my $done = 0;
    my $total = 0;
    while (!$done) {
        my $in_req = 0;
        my $body_cb = sub {
            return undef if $done;
            return undef if $per_req && $in_req >= $per_req;
            my @rows;
            my $limit = $chunk_n;
            $limit = $per_req - $in_req if $per_req && $per_req - $in_req < $limit;
            while (@rows < $limit) {
                my $row = defined $pending ? $pending : $fetch->();
                undef $pending;
                if (!defined $row) { $done = 1; last; }
                if ($hash_rows) {
                    $abort->('pass column names, or hashref rows when the column list is empty') if ref $row ne 'HASH';
                    $abort->('hashref row keys differ from the first row (' . join(',', @$cols) . ')', '21S01')
                        if keys(%$row) != $ncol || grep { !exists $row->{$_} } @$cols;
                    $row = [ @$row{@$cols} ];
                }
                else {
                    $abort->('each row must be an array reference') if ref $row ne 'ARRAY';
                    $abort->('row has ' . scalar(@$row) . " values for $ncol columns", '21S01') if @$row != $ncol;
                }
                push @rows, $row;
            }
            $in_req += @rows;
            return @rows ? DBD::ClickHouse::Format::tsv_build(\@rows, 0, $#rows, $ncol, $infos) : undef;
        };
        my $res = DBD::ClickHouse::_request($dbh,
            dbh => $dbh,
            sql => $sql,
            body_cb => $body_cb,
            query_in_url => 1,
            body_encoding => DBD::ClickHouse::_compression_codec($dbh->{ch}),
            settings => $settings,
            query_id => $attr->{clickhouse_query_id},
            expect_result => 0,
            raw => 1,
        );
        return if !$res;
        $total += $res->{written_rows} || $in_req;
        # Peek so a request is not opened for zero rows.
        if (!$done && !defined $pending) {
            $pending = $fetch->();
            $done = 1 if !defined $pending;
        }
    }
    return $total ? $total : '0E0';
}

# 0.02 behavior: JSONEachRow built in Perl, one request per chunk.
sub _insert_legacy {
    my ($dbh, $table, $columns, $types, $fetch, $chunk_n, $attr) = @_;
    my $sql = _insert_prefix($table, $columns);
    my $total = 0;
    my @chunk;
    my $flush = sub {
        return 1 if !@chunk;
        my $n = _insert_chunk($dbh, $sql, $columns, $types, \@chunk, $attr);
        return 0 if !defined $n;
        $total += $n;
        @chunk = ();
        return 1;
    };
    while (defined(my $row = $fetch->())) {
        if (@$columns) {
            return DBD::ClickHouse::_fail($dbh, -3, 'DBD::ClickHouse: each row must be an array reference', '42000')
                if ref $row ne 'ARRAY';
            return DBD::ClickHouse::_fail($dbh, -3,
                'DBD::ClickHouse: row has ' . scalar(@$row) . ' values for ' . scalar(@$columns) . ' columns', '21S01')
                if @$row != @$columns;
        }
        elsif (ref $row ne 'HASH') {
            return DBD::ClickHouse::_fail($dbh, -3,
                'DBD::ClickHouse: pass column names, or hashref rows when the column list is empty', '42000');
        }
        push @chunk, $row;
        $flush->() or return if @chunk >= $chunk_n;
    }
    $flush->() or return;
    return $total ? $total : '0E0';
}

sub _insert_prefix {
    my ($table, $columns, $format) = @_;
    my $qtable = DBD::ClickHouse::Parser::quote_qualified($table);
    my $sql = "INSERT INTO $qtable";
    if (@$columns) {
        $sql .= ' (' . join(', ', map { DBD::ClickHouse::Parser::quote_ident($_) } @$columns) . ')';
    }
    $sql .= ' FORMAT ' . ($format || 'JSONEachRow');
    return $sql;
}

sub _insert_chunk {
    my ($dbh, $sql, $columns, $types, $rows, $attr) = @_;
    my $body = '';
    if (@$columns) {
        for my $row (@$rows) {
            $body .= DBD::ClickHouse::Types::json_row($columns, $row, $types);
            $body .= "\n";
        }
    }
    else {
        for my $row (@$rows) {
            my @cols = sort keys %$row;
            my @vals = map { $row->{$_} } @cols;
            $body .= DBD::ClickHouse::Types::json_row(\@cols, \@vals, undef);
            $body .= "\n";
        }
    }
    my $settings = { %{ $dbh->{ch}{settings} || {} } };
    if ($attr->{clickhouse_settings}) {
        my $extra = eval { DBD::ClickHouse::_validate_settings($attr->{clickhouse_settings}) };
        return DBD::ClickHouse::_fail($dbh, -3, "DBD::ClickHouse: $@", 'HY000') if $@;
        $settings->{$_} = $extra->{$_} for keys %$extra;
    }
    my $enc = length($body) > 1024 ? DBD::ClickHouse::_compression_codec($dbh->{ch}) : '';
    my $res = DBD::ClickHouse::_request($dbh,
        dbh => $dbh,
        sql => $sql,
        body => $body,
        query_in_url => 1,
        body_encoding => $enc,
        settings => $settings,
        query_id => $attr->{clickhouse_query_id},
        expect_result => 0,
        raw => 1,
    );
    return if !$res;
    my $n = $res->{written_rows} || 0;
    return $n;
}

sub _internal_rows {
    my ($dbh, $sql) = @_;
    my ($outer, $sth) = _prepare_pair($dbh, $sql, { clickhouse_streaming => 0 });
    return if !$sth;
    $sth->{ch_internal} = 1;
    $sth->{ch_streaming} = 0;
    my $rc = eval { $outer->execute };
    return if $@ || !$rc;
    my @rows;
    while (my $row = $outer->fetchrow_arrayref) {
        push @rows, [ @$row ];
    }
    eval { $outer->finish };
    return \@rows;
}

sub _active_meta {
    my ($dbh, $label, $names, $types, $rows, $nullable) = @_;
    my ($outer, $sth) = DBI::_new_sth($dbh, { Statement => $label });
    $sth->{ch_meta_only} = 1;
    $sth->{ch_rows} = $rows;
    $sth->{ch_pos} = 0;
    $sth->{ch_executed} = 1;
    $sth->{ch_rows_fetched} = 0;
    $sth->{NAME} = $names;
    $sth->{TYPE} = $types;
    $sth->{PRECISION} = [ (undef) x @$names ];
    $sth->{SCALE} = [ (undef) x @$names ];
    $sth->{NULLABLE} = $nullable || [ (1) x @$names ];
    $sth->{ch_types} = [ ('String') x @$names ];
    $sth->{ch_is_num} = [ (0) x @$names ];
    $sth->{ch_max_length} = [ (0) x @$names ];
    $outer->STORE('NUM_OF_FIELDS' => scalar @$names);
    $outer->STORE('NUM_OF_PARAMS' => 0);
    $outer->STORE('Active' => 1);
    return $outer;
}

sub _like_sql {
    my ($column, $pattern) = @_;
    return '' if !defined $pattern || $pattern eq '%';
    my $lit = DBD::ClickHouse::Types::sql_string($pattern);
    if ($pattern =~ /[%_\\]/) {
        return " AND $column LIKE $lit";
    }
    return " AND $column = $lit";
}

sub _type_filter {
    my ($type) = @_;
    return undef if !defined $type || $type eq '' || $type eq '%';
    my @parts = split /,/, $type;
    my %want;
    for my $p (@parts) {
        $p =~ s/\A\s+|\s+\z//g;
        $p =~ s/\A['"]|['"]\z//g;
        $want{uc $p} = 1 if $p ne '';
    }
    return \%want;
}

sub _engine_type {
    my ($engine, $database) = @_;
    $engine = '' if !defined $engine;
    return 'VIEW' if $engine =~ /\A(?:View|MaterializedView|LiveView|WindowView)\z/;
    return 'SYSTEM TABLE' if defined $database && $database =~ /\A(?:system|information_schema|INFORMATION_SCHEMA)\z/;
    return 'TABLE';
}

sub _split_pk {
    my ($s) = @_;
    return () if !defined $s || $s eq '';
    my @out;
    my $cur = '';
    my $depth = 0;
    my $len = length $s;
    for (my $i = 0; $i < $len; $i++) {
        my $c = substr($s, $i, 1);
        if ($c eq '(') { $depth++; $cur .= $c; next; }
        if ($c eq ')') { $depth--; $cur .= $c; next; }
        if ($c eq ',' && $depth == 0) {
            $cur =~ s/\A\s+|\s+\z//g;
            push @out, _unquote_ident($cur) if $cur ne '';
            $cur = '';
            next;
        }
        $cur .= $c;
    }
    $cur =~ s/\A\s+|\s+\z//g;
    push @out, _unquote_ident($cur) if $cur ne '';
    return @out;
}

sub _unquote_ident {
    my ($s) = @_;
    if ($s =~ /\A`(.*)`\z/s) {
        $s = $1;
        $s =~ s/``/`/g;
    }
    return $s;
}

# -------------------------------------------------------------------------

package DBD::ClickHouse::st;

our $VERSION = '0.15';
our $imp_data_size = 0;

use strict;
use warnings;
use Carp qw(carp);

my %ST_RO = map { $_ => 1 } qw(
    clickhouse_summary
    clickhouse_types
    clickhouse_is_num
    clickhouse_max_length
    clickhouse_rows_fetched
    clickhouse_effective_bind_mode
    clickhouse_exception_name
    clickhouse_rendered
    clickhouse_effective_format
);

sub STORE {
    my ($sth, $key, $value) = @_;
    if ($key eq 'clickhouse_format') {
        my $f = eval { DBD::ClickHouse::Parser::parse_format($value) };
        if ($@) { (my $m = $@) =~ s/\s+\z//; return DBD::ClickHouse::_fail($sth, -1, "DBD::ClickHouse: $m", 'HY000'); }
        $sth->{ch_format} = $f;
        delete $sth->{ch_format_sticky};
        return 1;
    }
    if ($key eq 'clickhouse_epoch_dates') {
        $value = eval { DBD::ClickHouse::Parser::parse_bool($value, $key) };
        return DBD::ClickHouse::_fail($sth, -1, "DBD::ClickHouse: $@", 'HY000') if $@;
        $sth->{ch_epoch_dates} = $value ? 1 : 0;
        return 1;
    }
    if ($key eq 'clickhouse_settings') {
        my $copy = eval { DBD::ClickHouse::_validate_settings($value) };
        return DBD::ClickHouse::_fail($sth, -1, "DBD::ClickHouse: $@", 'HY000') if $@;
        $sth->{ch_settings} = { %$copy };
        return 1;
    }
    if ($key eq 'clickhouse_query_id') {
        if (defined $value && $value ne '' && $value !~ /\A[A-Za-z0-9_-]{1,128}\z/) {
            return DBD::ClickHouse::_fail($sth, -1, 'DBD::ClickHouse: invalid clickhouse_query_id', 'HY000');
        }
        $sth->{ch_query_id_set} = $value;
        return 1;
    }
    if ($key eq 'clickhouse_streaming') {
        $value = eval { DBD::ClickHouse::Parser::parse_bool($value, $key) };
        return DBD::ClickHouse::_fail($sth, -1, "DBD::ClickHouse: $@", 'HY000') if $@;
        $sth->{ch_streaming} = $value ? 1 : 0;
        return 1;
    }
    if ($key eq 'clickhouse_raw') {
        $value = eval { DBD::ClickHouse::Parser::parse_bool($value, $key) };
        return DBD::ClickHouse::_fail($sth, -1, "DBD::ClickHouse: $@", 'HY000') if $@;
        $sth->{ch_raw} = $value ? 1 : 0;
        return 1;
    }
    if ($key eq 'clickhouse_nested') {
        return DBD::ClickHouse::_fail($sth, -1, 'DBD::ClickHouse: clickhouse_nested must be perl, json, or text', 'HY000')
            if !defined $value || $value !~ /\A(?:perl|json|text)\z/i;
        $sth->{ch_nested} = lc $value;
        return 1;
    }
    if ($ST_RO{$key}) {
        carp "DBD::ClickHouse: $key is read-only";
        return 1;
    }
    if ($key =~ /\Aclickhouse_/) {
        carp "DBD::ClickHouse: unknown attribute $key ignored";
        return 1;
    }
    return $sth->SUPER::STORE($key, $value);
}

sub FETCH {
    my ($sth, $key) = @_;
    return { %{ $sth->{ch_settings} || {} } } if $key eq 'clickhouse_settings';
    return $sth->{ch_query_id} if $key eq 'clickhouse_query_id';
    return $sth->{ch_streaming} ? 1 : 0 if $key eq 'clickhouse_streaming';
    return $sth->{ch_raw} ? 1 : 0 if $key eq 'clickhouse_raw';
    return $sth->{ch_summary} if $key eq 'clickhouse_summary';
    return $sth->{ch_types} if $key eq 'clickhouse_types';
    return $sth->{ch_is_num} if $key eq 'clickhouse_is_num';
    return $sth->{ch_max_length} if $key eq 'clickhouse_max_length';
    return $sth->{ch_rows_fetched} || 0 if $key eq 'clickhouse_rows_fetched';
    return $sth->{ch_effective_bind_mode} if $key eq 'clickhouse_effective_bind_mode';
    return $sth->{ch_exception_name} if $key eq 'clickhouse_exception_name';
    return $sth->{ch_rendered} if $key eq 'clickhouse_rendered';
    return $sth->{ch_nested} if $key eq 'clickhouse_nested';
    return $sth->{ch_format} if $key eq 'clickhouse_format';
    return $sth->{ch_epoch_dates} ? 1 : 0 if $key eq 'clickhouse_epoch_dates';
    return $sth->{ch_effective_format} if $key eq 'clickhouse_effective_format';
    if ($key eq 'RowsInCache') {
        return 0 if $sth->{ch_stream};
        my $rows = $sth->{ch_rows} || [];
        my $pos = $sth->{ch_pos} || 0;
        my $left = @$rows - $pos;
        return $left > 0 ? $left : 0;
    }
    if ($key eq 'ParamValues') {
        my $b = $sth->{ch_bind} || [];
        my $f = $sth->{ch_bound} || [];
        my %pv;
        for my $i (0 .. $#$b) {
            $pv{$i + 1} = $b->[$i] if $f->[$i];
        }
        return \%pv;
    }
    if ($key =~ /\Aclickhouse_/) {
        return undef;
    }
    return $sth->SUPER::FETCH($key);
}

sub bind_param {
    my ($sth, $param, $value, $attr) = @_;
    return DBD::ClickHouse::_fail($sth, -3, 'DBD::ClickHouse: placeholder index must be a positive integer', 'HY000')
        if !defined $param || $param !~ /\A[1-9]\d*\z/;
    my $n = $sth->{NUM_OF_PARAMS} || 0;
    return DBD::ClickHouse::_fail($sth, -3, "DBD::ClickHouse: placeholder $param is out of range", '07009')
        if $param > $n;
    $sth->{ch_bind}[$param - 1] = $value;
    $sth->{ch_bound}[$param - 1] = 1;
    if (ref $attr eq 'HASH') {
        $sth->{ch_bind_attr}[$param - 1] = { %$attr };
    }
    elsif (defined $attr && !ref $attr) {
        $sth->{ch_bind_attr}[$param - 1] = { TYPE => $attr };
    }
    return 1;
}

sub execute {
    my ($sth, @vals) = @_;
    if ($sth->{ch_meta_only}) {
        $sth->{ch_pos} = 0;
        $sth->{ch_rows_fetched} = 0;
        $sth->STORE('Active', 1);
        my $n = @{ $sth->{ch_rows} || [] };
        $sth->{ch_row_count} = $n;
        return $n || '0E0';
    }
    $sth->finish if $sth->FETCH('Active') || $sth->{ch_stream};

    my $n = $sth->{NUM_OF_PARAMS} || 0;
    if (@vals) {
        return DBD::ClickHouse::_fail($sth, -3, "DBD::ClickHouse: execute called with " . scalar(@vals) . " values but $n placeholders", '07001')
            if @vals != $n;
        for my $i (0 .. $#vals) {
            $sth->{ch_bind}[$i] = $vals[$i];
            $sth->{ch_bound}[$i] = 1;
        }
    }
    elsif ($n) {
        for my $i (0 .. $n - 1) {
            return DBD::ClickHouse::_fail($sth, -3, 'DBD::ClickHouse: unbound placeholder ' . ($i + 1), '07001')
                unless $sth->{ch_bound}[$i];
        }
    }

    return if !_check_format($sth);

    my $dbh = $sth->{Database};
    my $mode = $dbh->{ch}{bind_mode} || 'client';
    my $rendered = eval {
        DBD::ClickHouse::_render($sth->{ch_scan}, $sth->{ch_bind}, $sth->{ch_bind_attr}, $mode);
    };
    return DBD::ClickHouse::_fail($sth, -3, "DBD::ClickHouse: $@", '42000') if $@;
    if ($rendered->{fallback} && !$dbh->{ch_fallback_warned}) {
        $dbh->{ch_fallback_warned} = 1;
        carp 'DBD::ClickHouse: server-side parameters exceed 32KiB; using client-side substitution';
    }
    $sth->{ch_effective_bind_mode} = $rendered->{mode};
    $sth->{ch_rendered} = $rendered->{sql};
    $sth->{ch_coerce_opt} = DBD::ClickHouse::_coerce_opt($sth, $dbh);
    $sth->{ch_rows} = undef;
    $sth->{ch_pos} = 0;
    $sth->{ch_rows_fetched} = 0;
    $sth->{ch_row_count} = -1;
    $sth->{ch_linebuf} = '';
    $sth->{ch_lineoff} = 0;
    $sth->{ch_bom_done} = 0;
    $sth->{ch_stream_done} = 0;
    $sth->{ch_qrows} = undef;
    $sth->{ch_qi} = 0;
    $sth->{ch_qend} = 0;
    $sth->{ch_qexc} = undef;
    $sth->{ch_qfail} = undef;
    $sth->{ch_qexc_text} = undef;
    $sth->{ch_rb_decoder} = undef;
    $sth->{ch_tsv_decoder} = undef;
    $sth->{ch_rb_scanned_to} = undef;
    $sth->{ch_json} = undef;

    my $streaming = $sth->{ch_streaming} && $sth->{ch_scan}{read} ? 1 : 0;
    # 0.11: result format. auto starts as RowBinary (then TSV, then JSON
    # when asked); a FORMAT clause naming one of the three wins. Anything
    # that is not a read keeps the 0.02 request shape.
    my $fmt = _choose_format($sth);
    my $tries = 0;
  TRY: {
    $tries++;
    # A format fallback aborts the previous stream; drop leftover body
    # so the JSON/TSV header is not read from the RowBinary bytes.
    $sth->{ch_linebuf} = '';
    $sth->{ch_lineoff} = 0;
    $sth->{ch_bom_done} = 0;
    $sth->{ch_stream_done} = 0;
    $sth->{ch_rb_decoder} = undef;
    $sth->{ch_tsv_decoder} = undef;
    $sth->{ch_rb_scanned_to} = undef;
    $sth->{ch_json} = undef;
    $sth->{ch_effective_format} = $sth->{ch_raw} ? 'raw' : $fmt;
    $sth->{ch_fmt} = $fmt;
    my %opt = (
        dbh => $dbh,
        sql => $rendered->{sql},
        streaming => $streaming,
        raw => $sth->{ch_raw} ? 1 : 0,
        format => $fmt,
        settings => DBD::ClickHouse::_merged_settings($dbh, $sth),
        query_id => $sth->{ch_query_id_set},
        server_params => $rendered->{params},
        internal => $sth->{ch_internal},
        expect_result => $sth->{ch_scan}{read} ? 1 : 0,
    );

    if ($streaming) {
        my $opened = DBD::ClickHouse::_request($sth, %opt);
        return if !$opened;
        $sth->{ch_stream} = $opened->{stream};
        $sth->{ch_summary} = $opened->{summary};
        $sth->{ch_exc_tag} = $opened->{exception_tag};
        $sth->{ch_server_tz} = $opened->{timezone} // $dbh->{ch_timezone};
        if ($sth->{ch_raw}) {
            DBD::ClickHouse::_assign_columns($sth, ['line'], ['String']);
        }
        elsif ($fmt eq 'json') {
            my $names = _expect_json_array($sth) or return;
            my $types = _expect_json_array($sth) or return;
            DBD::ClickHouse::_assign_columns($sth, $names, $types);
        }
        else {
            my $hdr = $fmt eq 'tsv' ? _expect_tsv_header($sth) : _expect_rowbinary_header($sth);
            return if !$hdr;
            my $next = _fallback_for($sth, $fmt, $hdr->{types});
            if ($next) {
                _abort_stream($sth);
                $fmt = $sth->{ch_format_sticky} = $next;
                redo TRY if $tries < 3;
            }
            DBD::ClickHouse::_assign_columns($sth, $hdr->{names}, $hdr->{types});
        }
        $sth->{ch_executed} = 1;
        $sth->{ch_row_count} = -1;
        $sth->STORE('Active', 1);
        return -1;
    }

    my $res = DBD::ClickHouse::_request($sth, %opt);
    return if !$res;
    $sth->{ch_server_tz} = $res->{timezone} // $dbh->{ch_timezone};
    my $decoded = DBD::ClickHouse::_consume_buffered($sth, $res,
        raw => $sth->{ch_raw} ? 1 : 0,
        format => $fmt,
        rb_opt => _rb_opt($sth),
        expect_result => $opt{expect_result},
        internal => $sth->{ch_internal},
    );
    return if !$decoded;
    if ($decoded->{is_result} && !$sth->{ch_raw} && $fmt ne 'json') {
        my $next;
        if ($decoded->{unsupported}) {
            $next = (grep { DBD::ClickHouse::_tsv_unsafe_type($_) } @{ $decoded->{types} || [] }) ? 'json' : 'tsv';
        }
        elsif ($fmt eq 'tsv') {
            $next = _fallback_for($sth, $fmt, $decoded->{types});
        }
        if ($next) {
            $fmt = $sth->{ch_format_sticky} = $next;
            redo TRY if $tries < 3;
        }
    }
    $sth->{ch_executed} = 1;
    if ($decoded->{is_result}) {
        DBD::ClickHouse::_assign_columns($sth, $decoded->{names}, $decoded->{types});
        my @rows;
        if ($decoded->{rows}) {
            @rows = @{ $decoded->{rows} };
            DBD::ClickHouse::_note_lengths($sth, $_) for @rows;
        }
        else {
            @rows = @{ DBD::ClickHouse::_coerce_rows($sth, $decoded->{raw_rows} || []) };
        }
        $sth->{ch_rows} = \@rows;
        $sth->{ch_pos} = 0;
        $sth->{ch_row_count} = scalar @rows;
        $sth->STORE('Active', 1);
        return @rows ? scalar @rows : '0E0';
    }
    $sth->STORE('NUM_OF_FIELDS', 0);
    $sth->STORE('Active', 0);
    my $written = $decoded->{written_rows} || 0;
    $sth->{ch_row_count} = $written;
    return $written ? $written : '0E0';
  }
}

# Which wire format this execute asks for.
sub _choose_format {
    my ($sth) = @_;
    return 'json' if $sth->{ch_raw} || !$sth->{ch_scan}{read};
    my $forced = $sth->{ch_scan}{format};
    if (defined $forced && $forced ne '') {
        my $k = $FORMAT_KEY{ uc $forced };
        return $k if $k;
    }
    return $sth->{ch_format_sticky} if $sth->{ch_format_sticky};
    my $f = $sth->{ch_format} || 'auto';
    # auto prefers RowBinary (faster for scalar columns) and falls back
    # to TSV or JSON after the header when a column cannot be decoded.
    return $f eq 'auto' ? 'rowbinary' : $f;
}

# After the header: undef to keep this format, or the format to re-send
# the statement with. Only reads are re-sent, and never when the SQL names
# its own FORMAT.
sub _fallback_for {
    my ($sth, $fmt, $types) = @_;
    my $forced = $sth->{ch_scan}{format};
    return undef if defined $forced && $forced ne '';
    return undef if !$sth->{ch_scan}{read};
    if ($fmt eq 'rowbinary') {
        my $dec = eval { DBD::ClickHouse::Format::rowbinary_decoder($types, _rb_opt($sth)) };
        if ($dec) { $sth->{ch_rb_decoder} = $dec; return undef; }
        $fmt = 'tsv';
        return (grep { DBD::ClickHouse::_tsv_unsafe_type($_) } @$types) ? 'json' : 'tsv';
    }
    if ($fmt eq 'tsv') {
        return (grep { DBD::ClickHouse::_tsv_unsafe_type($_) } @$types) ? 'json' : undef;
    }
    return undef;
}

sub _rb_opt {
    my ($sth) = @_;
    return {
        server_tz => $sth->{ch_server_tz},
        epoch_dates => $sth->{ch_epoch_dates} ? 1 : 0,
        keep_fixed_padding => $sth->{ch_keep_fixed} ? 1 : 0,
    };
}

sub _has_exception_block {
    my ($sth, $buf) = @_;
    my $tag = $sth->{ch_exc_tag};
    return index($buf, "__exception__\r\n$tag") >= 0 if defined $tag && $tag ne '';
    return $buf =~ /\n__exception__\r?\n/ ? 1 : 0;
}

# Pull at least $want bytes (or to EOF) into the line buffer.
sub _fill_buffer {
    my ($sth, $want) = @_;
    my $stream = $sth->{ch_stream} or return 0;
    my $buf = \$sth->{ch_linebuf};
    $$buf = '' if !defined $$buf;
    while (!$sth->{ch_stream_done} && length($$buf) - ($sth->{ch_lineoff} || 0) < $want) {
        my $chunk = eval { $stream->read_chunk };
        if ($@) {
            $sth->{ch_stream_done} = 1;
            # ClickHouse closes without the final chunk after writing an
            # exception block. Let the caller parse the block instead.
            return 1 if _has_exception_block($sth, $$buf);
            DBD::ClickHouse::_fail_http($sth, $@);
            return undef;
        }
        if (!defined $chunk) { $sth->{ch_stream_done} = 1; last; }
        $$buf .= $chunk;
    }
    return 1;
}

sub _expect_tsv_header {
    my ($sth) = @_;
    my @h;
    for (1 .. 2) {
        my $line = DBD::ClickHouse::_read_stream_line($sth);
        if (!defined $line) {
            DBD::ClickHouse::_fail($sth, -3, 'DBD::ClickHouse: streaming result ended before the header', 'HY000')
                unless $sth->err;
            _abort_stream($sth);
            return;
        }
        if ($line =~ /\r/ || $line =~ /\ACode:\s*\d+/) {
            DBD::ClickHouse::_stream_exception($sth, $line);
            _abort_stream($sth);
            return;
        }
        push @h, DBD::ClickHouse::Format::tsv_split($line);
    }
    return { names => $h[0], types => [ map { defined $_ ? "$_" : 'String' } @{ $h[1] } ] };
}

sub _expect_rowbinary_header {
    my ($sth) = @_;
    my $want = 4096;
    while (1) {
        my $ok = _fill_buffer($sth, $want);
        if (!defined $ok) { _abort_stream($sth); return; }
        my $off = $sth->{ch_lineoff} || 0;
        my $buf = \$sth->{ch_linebuf};
        my ($hdr, $pos) = eval { DBD::ClickHouse::Format::rowbinary_header($buf, $off, length $$buf) };
        if ($@ || (!$hdr && $sth->{ch_stream_done})) {
            my $text = substr($$buf, $off);
            if ($text =~ /Code:\s*\d+/) {
                DBD::ClickHouse::_fail_server($sth, 200, {}, $text, $sth->{ch_internal});
            }
            else {
                DBD::ClickHouse::_fail($sth, -3, 'DBD::ClickHouse: bad or truncated RowBinary header', 'HY000');
            }
            _abort_stream($sth);
            return;
        }
        if ($hdr) {
            $sth->{ch_lineoff} = $pos;
            return $hdr;
        }
        $want *= 4;
    }
}

sub _expect_json_array {
    my ($sth) = @_;
    my $line = DBD::ClickHouse::_read_stream_line($sth);
    if (!defined $line) {
        DBD::ClickHouse::_fail($sth, -3, 'DBD::ClickHouse: streaming result ended before the header', 'HY000')
            unless $sth->err;
        _abort_stream($sth);
        return;
    }
    if ($line eq '__exception__' || $line =~ /\ACode:\s*\d+/) {
        DBD::ClickHouse::_stream_exception($sth, $line);
        _abort_stream($sth);
        return;
    }
    my $vals = eval { DBD::ClickHouse::_json()->decode($line) };
    if ($@ || ref $vals ne 'ARRAY') {
        my $why = $@ ? "$@" : 'header is not a JSON array';
        $why =~ s/\s+\z//;
        DBD::ClickHouse::_fail($sth, -3, "DBD::ClickHouse: $why", 'HY000');
        _abort_stream($sth);
        return;
    }
    return $vals;
}

sub _check_format {
    my ($sth) = @_;
    my $fmt = $sth->{ch_scan}{format};
    return 1 if !defined $fmt || $fmt eq '';
    return 1 if $sth->{ch_raw};
    return 1 if !$sth->{ch_scan}{read};
    return 1 if $FORMAT_KEY{ uc $fmt };
    return DBD::ClickHouse::_fail($sth, -3,
        "DBD::ClickHouse: FORMAT $fmt cannot be decoded; omit FORMAT, use JSONCompactEachRowWithNamesAndTypes, TabSeparatedWithNamesAndTypes or RowBinaryWithNamesAndTypes, or set clickhouse_raw",
        '0A000');
}

sub _abort_stream {
    my ($sth) = @_;
    my $stream = delete $sth->{ch_stream};
    eval { $stream->abort } if $stream;
    $sth->STORE('Active', 0) if eval { $sth->FETCH('Active') };
}

sub rows {
    my ($sth) = @_;
    return -1 if !defined $sth->{ch_row_count};
    return $sth->{ch_row_count};
}

# DBI's fetch copies this row into the statement field buffer, and that
# buffer has SvUTF8 cleared first. Returning the buffer itself would hand
# the caller byte strings. _set_fbav copies; it does not steal the source
# scalars, so this array keeps its UTF-8 flags. bind_col still sees the
# field buffer.
sub _return_row {
    my ($sth, $row) = @_;
    $sth->_set_fbav($row);
    return $row;
}

sub fetch {
    my ($sth) = @_;
    if ($sth->{ch_stream}) {
        return _fetch_stream($sth);
    }
    return DBD::ClickHouse::_fail($sth, -3, 'DBD::ClickHouse: fetch without an active result', '24000')
        unless $sth->{ch_executed};
    my $rows = $sth->{ch_rows} || [];
    my $i = $sth->{ch_pos} || 0;
    if ($i >= @$rows) {
        $sth->finish;
        return undef;
    }
    $sth->{ch_pos} = $i + 1;
    $sth->{ch_rows_fetched} = ($sth->{ch_rows_fetched} || 0) + 1;
    return _return_row($sth, $rows->[$i]);
}

# Rows decoded together. A fetch per row spends more time entering Perl
# than decoding the row. 4096 is a few hundred kilobytes for the scalar
# shape this is aimed at; the byte cap keeps a wide string row in check.
my $STREAM_BATCH = 4096;
my $STREAM_BATCH_BYTES = 4 * 1048576;
# TSV/RowBinary: decode about this many bytes per batch.
my $BIN_BATCH_BYTES = 4 * 1048576;
# Compact the consumed prefix once it passes this many bytes.
my $BUF_COMPACT = 2 * 1048576;

sub _fetch_stream {
    my ($sth) = @_;
    my $q = $sth->{ch_qrows};
    if ($q) {
        my $i = $sth->{ch_qi};
        if ($i < @$q) {
            $sth->{ch_qi} = $i + 1;
            $sth->{ch_rows_fetched} = ($sth->{ch_rows_fetched} || 0) + 1;
            return _return_row($sth, $q->[$i]);
        }
    }
    return _fetch_raw_stream($sth) if $sth->{ch_raw};
    my $got = _fill_queue($sth);
    return $got if !$got;
    $sth->{ch_qi} = 1;
    $sth->{ch_rows_fetched} = ($sth->{ch_rows_fetched} || 0) + 1;
    return _return_row($sth, $sth->{ch_qrows}[0]);
}

# Decode the next batch into ch_qrows. Returns 1 when rows are queued,
# undef at the end (after finish) or on error (after set_err).
sub _fill_queue {
    my ($sth) = @_;
    $sth->{ch_qrows} = undef;
    $sth->{ch_qi} = 0;
    if (my $line = delete $sth->{ch_qexc}) {
        DBD::ClickHouse::_stream_exception($sth, $line);
        # finish clears err; keep the server error for the caller.
        my ($err, $str, $state) = ($sth->err, $sth->errstr, $sth->state);
        $sth->finish;
        return $sth->set_err($err || -3, $str || 'DBD::ClickHouse: server exception in the result stream', $state || 'HY000');
    }
    if (defined(my $text = delete $sth->{ch_qexc_text})) {
        $sth->{ch_stream_done} = 1;
        $sth->finish;
        return DBD::ClickHouse::_fail_server($sth, 200, {}, $text, $sth->{ch_internal});
    }
    if (my $msg = delete $sth->{ch_qfail}) {
        my $code = delete $sth->{ch_qfail_err};
        my $state = delete $sth->{ch_qfail_state};
        $sth->finish;
        return DBD::ClickHouse::_fail($sth, $code, $msg, $state);
    }
    if ($sth->{ch_qend}) {
        $sth->{ch_row_count} = $sth->{ch_rows_fetched} || 0;
        $sth->finish;
        return undef;
    }
    my $fmt = $sth->{ch_fmt} || 'json';
    my $batch = $fmt eq 'tsv' ? _prefetch_tsv($sth)
              : $fmt eq 'rowbinary' ? _prefetch_rowbinary($sth)
              : _prefetch_json($sth);
    if (!$batch || !@$batch) {
        return _fill_queue($sth) if $sth->{ch_qexc} || defined $sth->{ch_qexc_text} || $sth->{ch_qfail};
        if (my $err = $sth->err) {
            my ($str, $state) = ($sth->errstr, $sth->state);
            $sth->finish;
            return $sth->set_err($err, $str, $state);
        }
        # Clean end of a streamed result: rows() now reports the total.
        $sth->{ch_row_count} = $sth->{ch_rows_fetched} || 0;
        $sth->finish;
        return undef;
    }
    $sth->{ch_qrows} = $batch;
    return 1;
}

sub _fetch_raw_stream {
    my ($sth) = @_;
    my $line = DBD::ClickHouse::_read_stream_line($sth);
    if (!defined $line) {
        $sth->finish;
        return undef;
    }
    if ($line eq '') {
        return _fetch_raw_stream($sth);
    }
    if ($line =~ /\A__exception__\r?\z/ || $line =~ /\ACode:\s*\d+/) {
        DBD::ClickHouse::_stream_exception($sth, $line);
        my ($err, $str, $state) = ($sth->err, $sth->errstr, $sth->state);
        $sth->finish;
        return $sth->set_err($err || -3, $str || 'DBD::ClickHouse: server exception in the result stream', $state || 'HY000');
    }
    $sth->{ch_rows_fetched} = ($sth->{ch_rows_fetched} || 0) + 1;
    my $row = [ DBD::ClickHouse::_decode_raw_text($line) ];
    DBD::ClickHouse::_note_lengths($sth, $row);
    return _return_row($sth, $row);
}

sub _queue_fail {
    my ($sth, $msg) = @_;
    $sth->{ch_qfail} = $msg;
    $sth->{ch_qfail_err} = -3;
    $sth->{ch_qfail_state} = 'HY000';
}

# JSONCompactEachRow: the 0.02 loop, returning the batch.
sub _prefetch_json {
    my ($sth) = @_;
    my $json = $sth->{ch_json} || ($sth->{ch_json} = DBD::ClickHouse::_json());
    my (@lines, $end, $exc, $bytes);
    while (@lines < $STREAM_BATCH && ($bytes || 0) < $STREAM_BATCH_BYTES) {
        my $line = DBD::ClickHouse::_read_stream_line($sth);
        if (!defined $line) {
            return undef if $sth->err;
            $end = 1;
            last;
        }
        my $lead = substr($line, 0, 1);
        next if $lead eq '';
        if ($lead eq '_' || $lead eq 'C' || $lead eq "\r") {
            if ($lead eq "\r" || $line =~ /\A__exception__\r?\z/ || ($lead eq 'C' && $line =~ /\ACode:\s*\d+/)) {
                $exc = $line;
                last;
            }
        }
        $bytes += length $line;
        push @lines, $line;
    }
    my $batch;
    my $ok = eval {
        my @decoded;
        for my $line (@lines) {
            my $vals = $json->decode($line);
            die "row is not a JSON array\n" if ref $vals ne 'ARRAY';
            push @decoded, $vals;
        }
        $batch = DBD::ClickHouse::_coerce_rows($sth, \@decoded);
        1;
    };
    if (!$ok) {
        my $why = $@;
        $why = 'cannot decode result row' if !defined $why || $why eq '';
        $why =~ s/\s+\z//;
        $why =~ s/^DBD::ClickHouse: //;
        _queue_fail($sth, "DBD::ClickHouse: $why");
        return undef;
    }
    $sth->{ch_qexc} = $exc if $exc;
    $sth->{ch_qend} = 1 if $end && !$exc;
    return $batch;
}

# Text after an exception marker, plus whatever is left in the stream.
sub _drain_exception_text {
    my ($sth, $text) = @_;
    my $stream = $sth->{ch_stream};
    my $guard = 0;
    while ($stream && !$sth->{ch_stream_done} && $guard++ < 1000 && length($text) < 1_000_000) {
        my $chunk = eval { $stream->read_chunk };
        last if $@ || !defined $chunk;
        $text .= $chunk;
    }
    $sth->{ch_stream_done} = 1;
    return $text;
}

# TabSeparated: decode every complete line in about a megabyte of buffer.
sub _prefetch_tsv {
    my ($sth) = @_;
    my $ok = _fill_buffer($sth, $BIN_BATCH_BYTES);
    return undef if !defined $ok;
    my $buf = \$sth->{ch_linebuf};
    my $off = $sth->{ch_lineoff} || 0;
    my $last = rindex($$buf, "\n");
    my $chunk;
    if ($last >= $off) {
        $chunk = substr($$buf, $off, $last + 1 - $off);
        $$buf = substr($$buf, $last + 1);
    }
    elsif ($sth->{ch_stream_done}) {
        $chunk = substr($$buf, $off);
        $$buf = '';
        $chunk .= "\n" if $chunk ne '';
    }
    else {
        # No complete line yet: one row is longer than the buffer.
        my $have = length($$buf) - $off;
        if ($have > 64 * 1024 * 1024) {
            _queue_fail($sth, 'DBD::ClickHouse: result row exceeded 64MiB');
            return undef;
        }
        my $more = _fill_buffer($sth, $have + $BIN_BATCH_BYTES);
        return undef if !defined $more;
        return _prefetch_tsv($sth);
    }
    $sth->{ch_lineoff} = 0;
    if ($chunk eq '') {
        $sth->{ch_qend} = 1;
        return [];
    }
    my @lines = split /\n/, $chunk, -1;
    pop @lines;
    # TabSeparated never emits a raw CR; one marks the exception block.
    if ($chunk =~ tr/\r//) {
        my $i = 0;
        $i++ while $i < @lines && index($lines[$i], "\r") < 0;
        my $text = join "\n", @lines[$i .. $#lines];
        $text .= "\n" . $$buf if $$buf ne '';
        $$buf = '';
        $#lines = $i - 1;
        $sth->{ch_qexc_text} = _drain_exception_text($sth, $text);
    }
    elsif ($sth->{ch_stream_done} && $$buf eq '') {
        $sth->{ch_qend} = 1;
    }
    my $rows = eval {
        my $dec = $sth->{ch_tsv_decoder};
        if (!$dec && !defined $dec) {
            $dec = $sth->{ch_tsv_decoder} = DBD::ClickHouse::Format::tsv_decoder(
                $sth->{ch_typeinfo}, $sth->{ch_coerce_opt} || {});
        }
        if ($dec) {
            if ($sth->{ch_typeinfo} && ref($sth->{ch_typeinfo}[0]) eq 'HASH') {
                $sth->{ch_typeinfo}[0]{_row_ran} = 1;
            }
            $dec->(\@lines, $sth->{ch_max_length});
        }
        else {
            DBD::ClickHouse::_coerce_rows($sth, DBD::ClickHouse::Format::tsv_split_lines(\@lines));
        }
    };
    if (!$rows) {
        (my $why = $@ || 'cannot decode result row') =~ s/\s+\z//;
        _queue_fail($sth, "DBD::ClickHouse: $why");
        return undef;
    }
    return $rows;
}

# RowBinary: run the compiled decoder over about a megabyte of buffer.
sub _prefetch_rowbinary {
    my ($sth) = @_;
    my $dec = $sth->{ch_rb_decoder} or do { _queue_fail($sth, 'DBD::ClickHouse: RowBinary decoder missing'); return undef };
    my $ok = _fill_buffer($sth, $BIN_BATCH_BYTES);
    return undef if !defined $ok;
    my $buf = \$sth->{ch_linebuf};
    my $off = $sth->{ch_lineoff} || 0;
    my $end = length $$buf;
    my $exc;
    my $tag = $sth->{ch_exc_tag};
    if (defined $tag && $tag ne '') {
        my $needle = "__exception__\r\n$tag";
        my $scan = $off;
        if (defined $sth->{ch_rb_scanned_to} && $sth->{ch_rb_scanned_to} > $off) {
            $scan = $sth->{ch_rb_scanned_to} - length($needle);
            $scan = $off if $scan < $off;
        }
        my $at = index($$buf, $needle, $scan);
        if ($at >= 0) {
            my $start = $at;
            $start -= 2 if $start - 2 >= $off && substr($$buf, $start - 2, 2) eq "\r\n";
            $exc = substr($$buf, $start);
            $end = $start;
        }
        else {
            $sth->{ch_rb_scanned_to} = $end;
        }
    }
    my ($rows, $pos) = eval { $dec->($buf, $off, $end, 1e15, ($sth->{ch_stream_done} || defined $exc) ? 1 : 0, $sth->{ch_max_length}) };
    if (!$rows) {
        (my $why = $@ || 'cannot decode RowBinary row') =~ s/\s+\z//;
        _queue_fail($sth, "DBD::ClickHouse: $why");
        return undef;
    }
    if (defined $exc) {
        $sth->{ch_qexc_text} = _drain_exception_text($sth, $exc);
        $$buf = '';
        $sth->{ch_lineoff} = 0;
        return $rows;
    }
    if ($pos >= $BUF_COMPACT || $pos == $end) {
        $$buf = substr($$buf, $pos);
        $sth->{ch_lineoff} = 0;
        $sth->{ch_rb_scanned_to} = 0;
    }
    else {
        $sth->{ch_lineoff} = $pos;
    }
    if ($sth->{ch_stream_done}) {
        if (length($$buf) > ($sth->{ch_lineoff} || 0)) {
            my $rest = substr($$buf, $sth->{ch_lineoff} || 0);
            if ($rest =~ /Code:\s*\d+\./) { $sth->{ch_qexc_text} = $rest; }
            else { _queue_fail($sth, 'DBD::ClickHouse: RowBinary result ended inside a row'); }
            $$buf = '';
            $sth->{ch_lineoff} = 0;
        }
        else {
            $sth->{ch_qend} = 1;
        }
    }
    return @$rows || $sth->{ch_qend} || $sth->{ch_qfail} || defined $sth->{ch_qexc_text}
        ? $rows : _prefetch_rowbinary_more($sth);
}

# The buffer held only part of a row: make it bigger and retry.
sub _prefetch_rowbinary_more {
    my ($sth) = @_;
    my $have = length($sth->{ch_linebuf}) - ($sth->{ch_lineoff} || 0);
    my $ok = _fill_buffer($sth, $have + $BIN_BATCH_BYTES);
    return undef if !defined $ok;
    return _prefetch_rowbinary($sth);
}

# 0.10: hand back decoded rows a batch at a time, skipping the per-row DBI
# fetch. Returns an array ref of row array refs (each a new array the
# caller may keep), or undef at the end of the result.
sub clickhouse_fetch_batch {
    my ($sth, $max) = @_;
    $max = 0 if !defined $max || $max !~ /\A\d+\z/;
    return undef if !$sth->FETCH('Active') && !$sth->{ch_stream};
    if (!$sth->{ch_stream}) {
        my $rows = $sth->{ch_rows} || [];
        my $i = $sth->{ch_pos} || 0;
        if ($i >= @$rows) { $sth->finish; return undef; }
        if (!$max && $i == 0) {
            $sth->{ch_pos} = @$rows;
            $sth->{ch_rows_fetched} = ($sth->{ch_rows_fetched} || 0) + @$rows;
            my $out = $rows;
            $sth->finish;
            return $out;
        }
        my $j = $max ? $i + $max - 1 : $#$rows;
        $j = $#$rows if $j > $#$rows;
        $sth->{ch_pos} = $j + 1;
        $sth->{ch_rows_fetched} = ($sth->{ch_rows_fetched} || 0) + ($j - $i + 1);
        return [ @$rows[$i .. $j] ];
    }
    if ($sth->{ch_raw}) {
        my @out;
        while (!$max || @out < $max) {
            my $r = _fetch_raw_stream($sth) or last;
            push @out, [ @$r ];
        }
        return @out ? \@out : undef;
    }
    # Streaming: when $max is 0, steal the next decoded batch array instead
    # of copying pointers into a side array (fetchall does this in a loop).
    if (!$max) {
        my $q = $sth->{ch_qrows};
        my $i = $sth->{ch_qi} || 0;
        if (!$q || $i >= @$q) {
            return undef unless _fill_queue($sth);
            $q = $sth->{ch_qrows};
            $i = $sth->{ch_qi} || 0;
        }
        my $n = @$q - $i;
        return undef if $n <= 0;
        $sth->{ch_qi} = @$q;
        $sth->{ch_rows_fetched} = ($sth->{ch_rows_fetched} || 0) + $n;
        if ($i == 0) {
            $sth->{ch_qrows} = undef;
            return $q;
        }
        return [ @$q[$i .. $#$q] ];
    }
    my @out;
    while (@out < $max) {
        my $q = $sth->{ch_qrows};
        my $i = $sth->{ch_qi} || 0;
        if (!$q || $i >= @$q) {
            my $got = _fill_queue($sth);
            last if !$got;
            next;
        }
        my $take = @$q - $i;
        $take = $max - @out if $take > $max - @out;
        push @out, @$q[$i .. $i + $take - 1];
        $sth->{ch_qi} = $i + $take;
        $sth->{ch_rows_fetched} = ($sth->{ch_rows_fetched} || 0) + $take;
    }
    return @out ? \@out : undef;
}

# Fast path for fetchall_arrayref() / selectall_arrayref() with no slice
# (or an empty array slice) and no row limit. Other forms go to DBI.
sub fetchall_arrayref {
    my ($sth, $slice, $max_rows) = @_;
    my $plain = (!defined $slice || (ref $slice eq 'ARRAY' && !@$slice)) && !defined $max_rows;
    return $sth->SUPER::fetchall_arrayref($slice, $max_rows) if !$plain || $sth->{ch_raw} || $sth->{ch_meta_only};
    return [] if !$sth->FETCH('Active') && !$sth->{ch_stream};
    # Buffered result, nothing fetched yet: hand the caller the already
    # decoded array. finish only drops the statement's pointer to it.
    if (!$sth->{ch_stream} && !($sth->{ch_pos} || 0) && $sth->{ch_rows}) {
        my $rows = $sth->{ch_rows};
        $sth->{ch_pos} = @$rows;
        $sth->{ch_rows_fetched} = @$rows;
        $sth->finish;
        return $rows;
    }
    my @all;
    while (my $b = clickhouse_fetch_batch($sth, 0)) {
        push @all, @$b;
    }
    return undef if $sth->err;
    return \@all;
}

sub finish {
    my ($sth) = @_;
    my $stream = delete $sth->{ch_stream};
    if ($stream) {
        if ($sth->{ch_stream_done}) {
            eval { $stream->finish };
        }
        else {
            eval { $stream->abort };
        }
    }
    $sth->{ch_linebuf} = '';
    $sth->{ch_lineoff} = 0;
    $sth->{ch_qrows} = undef;
    $sth->{ch_qi} = 0;
    $sth->{ch_qend} = 0;
    $sth->{ch_qexc} = undef;
    $sth->{ch_qexc_text} = undef;
    $sth->{ch_qfail} = undef;
    $sth->{ch_tsv_decoder} = undef;
    $sth->{ch_rb_scanned_to} = undef;
    $sth->{ch_rows} = undef if !$sth->{ch_meta_only};
    $sth->STORE('Active', 0) if eval { $sth->FETCH('Active') };
    return 1;
}

sub DESTROY {
    my ($sth) = @_;
    return if ${^GLOBAL_PHASE} && ${^GLOBAL_PHASE} eq 'DESTRUCT';
    eval { $sth->finish if $sth->FETCH('Active') || $sth->{ch_stream}; };
}

sub execute_for_fetch {
    my ($sth, $fetch_tuple_sub, $tuple_status) = @_;
    my $batch = $sth->{ch_batch};
    if (!$batch) {
        return $sth->SUPER::execute_for_fetch($fetch_tuple_sub, $tuple_status);
    }
    ($tuple_status) ? @$tuple_status = () : $tuple_status = [];
    # 0.10: a plain "(?, ?, ...)" tuple list streams every tuple through one
    # TabSeparated request instead of one VALUES request per batch_size.
    if (my $head = _tsv_batch_head($sth, $batch)) {
        my ($err, $errstr, $state, $sent) = _run_stream_tsv($sth, $batch, $fetch_tuple_sub, $head);
        if (defined $err) {
            push @$tuple_status, [ $err, $errstr, $state ] for 1 .. ($sent || 1);
            return $sth->set_err($err, "executing $sent tuples failed: $errstr", $state || 'HY000');
        }
        push @$tuple_status, 1 for 1 .. $sent;
        $sth->{ch_effective_bind_mode} = 'client';
        my $tuples = $sent || '0E0';
        return $tuples unless wantarray;
        return ($tuples, $sent);
    }
    my $size = $sth->{ch_batch_size} || 1000;
    $size = 1000 if $size < 1;
    my @chunk;
    my $rc_total = 0;
    my $err_count = 0;
    my ($fail_err, $fail_str, $fail_state);

    my $flush = sub {
        return 1 if !@chunk;
        my ($err, $errstr, $state, $written) = _run_chunk($sth, $batch, \@chunk);
        if (defined $err) {
            $err_count += @chunk;
            $fail_err = $err;
            $fail_str = $errstr;
            $fail_state = $state;
            push @$tuple_status, [ $err, $errstr, $state ] for @chunk;
            @chunk = ();
            return 0;
        }
        push @$tuple_status, 1 for @chunk;
        $rc_total += $written if defined $written && $written > 0;
        @chunk = ();
        return 1;
    };

    while (my $tuple = $fetch_tuple_sub->()) {
        push @chunk, $tuple;
        if (@chunk >= $size) {
            last if !$flush->();
        }
    }
    $flush->() if @chunk && !$err_count;

    my $tuples = @$tuple_status;
    if ($err_count) {
        my $msg = "executing $tuples generated $err_count errors";
        $msg .= ": $fail_str" if defined $fail_str && $fail_str ne '';
        return $sth->set_err($fail_err || $DBI::stderr || -1, $msg, $fail_state || 'HY000');
    }
    $sth->{ch_effective_bind_mode} = 'client';
    $tuples ||= '0E0';
    return $tuples unless wantarray;
    return ($tuples, $rc_total);
}

sub _run_chunk {
    my ($sth, $batch, $chunk) = @_;
    my $dbh0 = $sth->{Database};
    # 0.10: a plain "(?, ?, ...)" tuple goes as one TabSeparated request.
    if (($dbh0->{ch}{insert_format} // 'tsv') eq 'tsv'
        && $batch->{tuple} =~ /\A\(\s*\?(?:\s*,\s*\?)*\s*\)\z/
        && $batch->{prefix} =~ /\A(.*?)\bVALUES\s*\z/is) {
        return _run_chunk_tsv($sth, $batch, $chunk, $1);
    }
    my @tuples;
    for my $tuple (@$chunk) {
        my $sql = eval {
            my $scan = DBD::ClickHouse::Parser::scan_statement($batch->{tuple});
            my $r = DBD::ClickHouse::_render($scan, $tuple, $sth->{ch_bind_attr}, 'client');
            $r->{sql};
        };
        if ($@) {
            my $msg = $@;
            $msg =~ s/\s+\z//;
            return (-3, "DBD::ClickHouse: $msg", '42000', 0);
        }
        push @tuples, $sql;
    }
    my $sql = $batch->{prefix} . join(', ', @tuples);
    my $dbh = $sth->{Database};
    my $re = $sth->FETCH('RaiseError');
    my $pe = $sth->FETCH('PrintError');
    $sth->STORE('RaiseError', 0);
    $sth->STORE('PrintError', 0);
    $sth->{ch_rendered} = $sql;
    my $res = DBD::ClickHouse::_request($sth,
        dbh => $dbh,
        sql => $sql,
        streaming => 0,
        raw => 1,
        settings => DBD::ClickHouse::_merged_settings($dbh, $sth),
        query_id => $sth->{ch_query_id_set},
        server_params => {},
        internal => $sth->{ch_internal},
        expect_result => 0,
    );
    my ($err, $errstr, $state, $written);
    if (!$res) {
        $err = $sth->err;
        $errstr = $sth->errstr;
        $state = $sth->state;
    }
    else {
        $written = $res->{written_rows} || 0;
        $sth->{ch_executed} = 1;
    }
    $sth->STORE('RaiseError', $re) if defined $re;
    $sth->STORE('PrintError', $pe) if defined $pe;
    return ($err, $errstr, $state, $written) if defined $err;
    return (undef, undef, undef, $written);
}

sub _tsv_batch_head {
    my ($sth, $batch) = @_;
    my $dbh = $sth->{Database};
    return if ($dbh->{ch}{insert_format} // 'tsv') ne 'tsv';
    return if $batch->{tuple} !~ /\A\(\s*\?(?:\s*,\s*\?)*\s*\)\z/;
    return if $batch->{prefix} !~ /\A(.*?)\bVALUES\s*\z/is;
    my $head = $1;
    $head =~ s/\s+\z//;
    return $head;
}

# Stream tuples from $fetch as one chunked TabSeparated INSERT. Returns
# (err, errstr, state, tuples_sent); err is undef on success.
sub _run_stream_tsv {
    my ($sth, $batch, $fetch, $head) = @_;
    my $n = $batch->{params};
    my $dbh = $sth->{Database};
    my $attrs = $sth->{ch_bind_attr} || [];
    my $infos;
    if (grep { ref $_ eq 'HASH' && defined $_->{clickhouse_type} } @$attrs) {
        $infos = [ map { (ref $attrs->[$_] eq 'HASH' && defined $attrs->[$_]{clickhouse_type})
            ? DBD::ClickHouse::Types::parse_type($attrs->[$_]{clickhouse_type}) : undef } 0 .. $n - 1 ];
    }
    my $first = $fetch->();
    return (undef, undef, undef, 0) if !$first;
    my $per = $dbh->{ch}{insert_chunk} || 100000;
    $per = 100000 if $per < 1;
    my $sent = 0;
    my $pending = $first;
    my $done = 0;
    my $body_cb = sub {
        return undef if $done;
        my @rows;
        while (@rows < $per) {
            my $t = $pending || $fetch->();
            $pending = undef;
            if (!$t) { $done = 1; last }
            die bless({ fail => [ -3, 'DBD::ClickHouse: execute_array tuple has ' . scalar(@$t) . " values for $n placeholders", '07001' ] },
                'DBD::ClickHouse::InsertAbort') if @$t != $n;
            push @rows, $t;
        }
        return undef if !@rows;
        $sent += @rows;
        return DBD::ClickHouse::Format::tsv_build(\@rows, 0, $#rows, $n, $infos);
    };
    my $sql = "$head FORMAT TabSeparated";
    my $re = $sth->FETCH('RaiseError');
    my $pe = $sth->FETCH('PrintError');
    $sth->STORE('RaiseError', 0);
    $sth->STORE('PrintError', 0);
    $sth->{ch_rendered} = $sql;
    my $res = DBD::ClickHouse::_request($sth,
        dbh => $dbh,
        sql => $sql,
        body_cb => $body_cb,
        query_in_url => 1,
        body_encoding => DBD::ClickHouse::_compression_codec($dbh->{ch}),
        streaming => 0,
        raw => 1,
        settings => DBD::ClickHouse::_merged_settings($dbh, $sth),
        query_id => $sth->{ch_query_id_set},
        server_params => {},
        internal => $sth->{ch_internal},
        expect_result => 0,
    );
    my @r = $res ? (undef, undef, undef, $sent) : ($sth->err || -3, $sth->errstr, $sth->state, $sent);
    $sth->{ch_executed} = 1 if $res;
    $sth->{ch_row_count} = $sent if $res;
    $sth->STORE('RaiseError', $re) if defined $re;
    $sth->STORE('PrintError', $pe) if defined $pe;
    return @r;
}

sub _run_chunk_tsv {
    my ($sth, $batch, $chunk, $head) = @_;
    my $n = $batch->{params};
    for my $t (@$chunk) {
        return (-3, 'DBD::ClickHouse: execute_array tuple has ' . scalar(@$t) . " values for $n placeholders", '07001', 0)
            if @$t != $n;
    }
    my $attrs = $sth->{ch_bind_attr} || [];
    my $infos;
    if (grep { ref $_ eq 'HASH' && defined $_->{clickhouse_type} } @$attrs) {
        $infos = [ map { (ref $attrs->[$_] eq 'HASH' && defined $attrs->[$_]{clickhouse_type})
            ? DBD::ClickHouse::Types::parse_type($attrs->[$_]{clickhouse_type}) : undef } 0 .. $n - 1 ];
    }
    my $body = DBD::ClickHouse::Format::tsv_build($chunk, 0, $#$chunk, $n, $infos);
    $head =~ s/\s+\z//;
    my $sql = "$head FORMAT TabSeparated";
    my $dbh = $sth->{Database};
    my $re = $sth->FETCH('RaiseError');
    my $pe = $sth->FETCH('PrintError');
    $sth->STORE('RaiseError', 0);
    $sth->STORE('PrintError', 0);
    $sth->{ch_rendered} = $sql;
    my $sent = 0;
    my $res = DBD::ClickHouse::_request($sth,
        dbh => $dbh,
        sql => $sql,
        body_cb => sub { return undef if $sent++; return $body },
        query_in_url => 1,
        body_encoding => DBD::ClickHouse::_compression_codec($dbh->{ch}),
        streaming => 0,
        raw => 1,
        settings => DBD::ClickHouse::_merged_settings($dbh, $sth),
        query_id => $sth->{ch_query_id_set},
        server_params => {},
        internal => $sth->{ch_internal},
        expect_result => 0,
    );
    my @r = $res ? (undef, undef, undef, $res->{written_rows} || scalar @$chunk)
                 : ($sth->err, $sth->errstr, $sth->state, 0);
    $sth->{ch_executed} = 1 if $res;
    $sth->STORE('RaiseError', $re) if defined $re;
    $sth->STORE('PrintError', $pe) if defined $pe;
    return @r;
}

1;

__END__

=head1 NAME

DBD::ClickHouse - DBI driver for ClickHouse over HTTP

=head1 SYNOPSIS

  use DBI;

  my $dbh = DBI->connect(
      'dbi:ClickHouse:database=default;host=localhost;port=8123',
      $user, $password,
      { RaiseError => 1, PrintError => 0 },
  );

  my $rows = $dbh->selectall_arrayref(
      'SELECT city, temp_c FROM observations WHERE day = ?',
      { Slice => {} },
      '2026-01-15',
  );

  my $sth = $dbh->prepare('INSERT INTO observations (city, temp_c) VALUES (?, ?)');
  $sth->execute('Seattle', 11.5);

  $dbh->disconnect;

=head1 DESCRIPTION

B<AI disclosure:> this module was written with AI assistance. The maintainer,
Mike Schienle, reviewed, tested, and released it. See F<AI_POLICY.md> in the
distribution.

The maintainer uses DBD::ClickHouse in production, in his own weather-data
processing pipelines.

DBD::ClickHouse is a pure-Perl L<DBI> driver for ClickHouse. It speaks the
ClickHouse HTTP interface (port 8123, or 8443 with TLS) and is intended for
queries, DDL, metadata, and small or medium inserts. It is the library
equivalent of the C<clickhouse-client> invocations many scripts shell out to.

Bulk loading through an external pipe or C<clickhouse-client> CSV stream is
not this driver's job. L</clickhouse_insert> and C<execute_array> cover
multi-row inserts that still fit in a request.

The driver targets Perl 5.16 or newer and ClickHouse servers that provide
C<TabSeparatedWithNamesAndTypes>, C<RowBinaryWithNamesAndTypes> and
C<JSONCompactEachRowWithNamesAndTypes> (current 23.x through 26.x releases).
Version 0.11 was tested against ClickHouse 26.10.2.103.

=head1 TRANSPORT AND DESIGN

ClickHouse has two client protocols. The native TCP protocol is fast and
precise, and it is also version-fragile: a client has to track blocks,
revisions, and every nested type. The HTTP interface is stable, already
speaks TLS, and is what C<clickhouse-client> uses when you pass C<--port 8123>.
For queries and modest inserts from the same host or the LAN, HTTP is the
robust choice. This driver does not implement the native protocol.

=head2 Result formats (0.10)

Every result format carries column names and ClickHouse types ahead of the
rows, which is enough to fill DBI's C<NAME>, C<TYPE>, C<PRECISION>, C<SCALE>,
and C<NULLABLE> without a second round trip. C<clickhouse_format> picks the
wire format:

=over 4

=item C<auto> (default)

C<RowBinaryWithNamesAndTypes> when every column can be decoded (see
C<rowbinary> below), otherwise the same fallbacks as asking for
C<rowbinary> explicitly: TSV, then JSON for composite types. The format
actually used is in C<clickhouse_effective_format>.

=item C<rowbinary>

C<RowBinaryWithNamesAndTypes>, opt-in. Decoded by a generated per-result
Perl routine: the fastest reader for wide numeric results. Supported column
types: (U)Int8-64, Float32/64, Bool, String, FixedString, Date, Date32,
DateTime[(tz)], DateTime64(p[, tz]), UUID, IPv4, Enum8/16, Decimal up to 18
digits, and C<Nullable>/C<LowCardinality> of those. Anything else (for
example Int128/256, wide Decimal, IPv6, composite types) makes the driver
re-run the query as C<tsv> (or C<json> for composite types). DateTime
values are formatted in the column time zone, or the server time zone, as
the same strings C<tsv> returns; set C<clickhouse_epoch_dates> to get epoch
seconds (C<DateTime>) and fractional epoch seconds (C<DateTime64>) instead.
C<Date>/C<Date32> stay C<YYYY-MM-DD>. Float32 values are exact. Columns with
C<Nullable> take a slower general path than non-nullable results.

=item C<json>

C<JSONCompactEachRowWithNamesAndTypes>, the only format in 0.02 and still
the fallback for composite types.

=back

A query that already ends in an explicit C<FORMAT> clause is never
rewritten. Read the format actually used from the statement attribute
C<clickhouse_effective_format>.

For C<json>: the first line is column names, the second is ClickHouse types,
and each later line is one row. Integers wider than 32 bits, decimals,
and non-finite floats are requested as JSON strings so Perl does not round
them. C<Float32> values are snapped with C<pack('f')> because JSON prints both
C<Float32> and C<Float64> in decimal.

RowBinary would preserve raw bytes and exact float bits with less parsing, at
the cost of a hand-written decoder for C<Array>, C<Map>, C<Tuple>, C<Variant>,
and the rest of the type system. JSON plus the quote settings is the smaller
surface that still round-trips the types this driver promises. The cost is
documented under L</LIMITATIONS>: a ClickHouse C<String> that is not valid
UTF-8 is replaced by the server before it becomes JSON.

Placeholders are C<?> and are substituted in the client by default, which is
the same idea as DBD::MariaDB's emulated prepare. The server never sees a raw
C<?>. Set C<clickhouse_bind_mode> to C<server> to send ClickHouse
C<{name:Type}> parameters instead. Server parameters travel in the URL, so a
statement whose encoded parameters exceed 32KiB falls back to client
substitution. C<prepare> does not contact the server.

=head1 REQUIREMENTS

=over 4

=item * Perl 5.16 or newer

=item * L<DBI> 1.643 or newer

=item * Core modules at runtime: L<JSON::PP>, L<Encode>, L<IO::Socket::INET>, L<IO::Compress::Gzip>, L<Compress::Raw::Zlib>

=item * L<Cpanel::JSON::XS> 4 or L<JSON::XS> 4, recommended. Result rows are decoded with the first of those that loads, and with L<JSON::PP> otherwise. The pure-Perl decoder is fine for short queries and much too slow for large streams.

=item * L<IO::Socket::SSL> 2.0 or newer when the DSN sets C<ssl=1>

=item * L<IO::Compress::Zstd> 2.0 or newer (optional, suggested) when C<compression=zstd> or C<< clickhouse_compression =E<gt> 'zstd' >> is requested

=item * A ClickHouse HTTP endpoint

=back

DBI itself is XS and needs a compiler. DBD::ClickHouse does not. The JSON
modules above are optional and, on a Mac, C<cpanm Cpanel::JSON::XS> is the
one to install if large selects matter.

=head1 CONNECTING

  DBI->connect($dsn, $user, $password, \%attr);

The DSN looks like C<dbi:ClickHouse:> followed by C<key=value> pairs
separated by semicolons. Unknown keys are sent to ClickHouse as settings.

  dbi:ClickHouse:database=default;host=localhost;port=8123
  dbi:ClickHouse:database=default;host=ch.example.net;port=8443;ssl=1
  dbi:ClickHouse:url=http://127.0.0.1:8123/?database=default
  dbi:ClickHouse:host=localhost;max_threads=2;connect_timeout=5

The user and password belong in C<connect>'s second and third arguments.
A password in the DSN works and is kept out of the handle's public
attributes, trace output, and the request URL. An empty password omits
C<X-ClickHouse-Key>, which is what the default user on a local server expects.

=head2 DSN keys

=over 4

=item host, port

Default host is C<localhost>. Default port is 8123, or 8443 when C<ssl=1>.

=item database

Default database. Sent on every request. Change it later with
C<clickhouse_database>. There is no schema level.

=item ssl, ssl_verify, ssl_ca_file, ssl_ca_path, ssl_cert, ssl_key, ssl_hostname

C<ssl=1> turns on HTTPS. Certificate verification is on unless
C<ssl_verify=0>. Client certificates are optional.

=item compression

Boolean or codec name: C<0>, C<1>, C<gzip>, or C<zstd> (case-insensitive).
Defaults to C<0> (off) for loopback hosts (C<localhost>, C<127.0.0.0/8>,
C<::1>), where compression costs more CPU than it saves, and C<1> (gzip)
for remote hosts. When gzip is active, the driver sends
C<Accept-Encoding: gzip> and gzips insert bodies. When C<zstd> is requested
(including explicitly on loopback), the driver loads the optional
L<IO::Compress::Zstd> and L<IO::Uncompress::UnZstd> modules at runtime,
sends C<Accept-Encoding: zstd, gzip> (so servers that only support gzip can
still compress responses), and compresses insert bodies with zstd (level 3).
Over LAN or WAN links, zstd is typically much faster than gzip at a similar
or better ratio for large bulk inserts and wide selects; loopback transfers
remain uncompressed by default. If C<zstd> is requested when
L<IO::Compress::Zstd> is not installed, C<connect> or the attribute store
fails with a clear error suggesting C<compression=gzip> or C<compression=0>,
and a failed runtime attribute change keeps the previous setting.
C<< $dbh-E<gt>{clickhouse_compression} >> returns C<'zstd'> when zstd is
active, and C<1> or C<0> otherwise.

=item format

C<auto> (default: RowBinary, with TSV/JSON fallback), C<tsv>, C<rowbinary>,
or C<json>. See L</Result formats (0.10)>.

=item epoch_dates

Default off. With C<format=rowbinary>, return C<DateTime>/C<DateTime64> as
epoch seconds instead of formatted strings.

=item insert_format

C<tsv> (default) or C<legacy> (the 0.02 C<JSONEachRow> chunked inserts).

=item insert_rows_per_request

Default 0: one streamed HTTP request per L</clickhouse_insert> call. A
positive value starts a new request every that many rows.

=item connect_timeout, read_timeout, write_timeout, timeout

Seconds. C<timeout> sets all three. Defaults are 10, 300, and 300. C<0>
disables the corresponding read or write deadline. A read deadline covers
the wait for the first byte, so a buffered query that runs longer than
C<read_timeout> fails on the client.

=item session_id, session_timeout

Optional ClickHouse session. Temporary tables live in the session. A session
runs one query at a time; finish a streaming statement before starting another.

=item bind_mode

C<client> (default) or C<server>.

=item streaming

Default for new statements. On. Set C<< clickhouse_streaming => 0 >> (or C<streaming=0> in the DSN) for the pre-0.11 buffered behaviour. See L</STREAMING>.

=item nested

C<perl> (default), C<json>, or C<text>. Controls C<Array>, C<Map>, and C<Tuple>
results.

=item batch_size, insert_chunk

Defaults 1000 and 100000. C<batch_size> is the C<execute_array> tuple chunk
for statements that cannot use the TSV path and the row batch for C<json>
streaming. C<insert_chunk> is the number of rows per HTTP body chunk in a
streamed insert (0.02: rows per request, default 5000).

=item auto_reconnect

Default on. A dead socket is reopened. A request that was fully written is
not retried, because ClickHouse would run an insert twice.

=item keep_fixed_padding

Default off. C<FixedString> values lose trailing NUL padding unless this is set.

=item Any other key

Passed through as a ClickHouse setting, for example C<max_threads=4>.
The name C<query> is rejected. Settings that change the output format can
break the decoder; use C<clickhouse_raw> for a custom C<FORMAT>.

=back

=head1 ATTRIBUTES

Application attributes such as C<RaiseError>, C<PrintError>, C<HandleError>,
C<ChopBlanks>, and C<ShowErrorStatement> behave as L<DBI> documents.
C<AutoCommit> is always on. Assigning a false value throws.

Driver attributes use the C<clickhouse_> prefix. They can be set in
C<connect>'s attribute hash, assigned on the database handle, or, where noted,
passed to C<prepare>.

=head2 Database handle

C<clickhouse_database>, C<clickhouse_host>, C<clickhouse_port>,
C<clickhouse_user>, C<clickhouse_compression>, the timeout attributes,
C<clickhouse_session_id>, C<clickhouse_session_timeout>,
C<clickhouse_bind_mode>, C<clickhouse_streaming>, C<clickhouse_nested>,
C<clickhouse_batch_size>, C<clickhouse_insert_chunk>,
C<clickhouse_auto_reconnect>, C<clickhouse_keep_fixed_padding>,
C<clickhouse_format>, C<clickhouse_epoch_dates>,
C<clickhouse_insert_format>, C<clickhouse_insert_rows_per_request>,
C<clickhouse_ssl> and the other C<clickhouse_ssl_*> keys, and
C<clickhouse_settings> (a hash reference).

C<clickhouse_password> is write-only.

Read-only: C<clickhouse_server_version>, C<clickhouse_server_info> (hash with
C<version>, C<display_name>, C<timezone>, C<protocol>), C<clickhouse_summary>,
C<clickhouse_query_id>, C<clickhouse_exception_name>.

C<clickhouse_summary> is the latest user statement's C<X-ClickHouse-Summary>:
C<read_rows>, C<read_bytes>, C<written_rows>, C<written_bytes>,
C<total_rows_to_read>, C<result_rows>, C<result_bytes>, C<elapsed_ns>,
C<memory_usage>, when the server sends them. Internal catalog queries do not
replace it.

=head2 Statement handle

Set before C<execute>: C<clickhouse_settings>, C<clickhouse_query_id>,
C<clickhouse_streaming>, C<clickhouse_raw>, C<clickhouse_nested>,
C<clickhouse_format>, C<clickhouse_epoch_dates>.

Read after C<execute>: C<clickhouse_summary>, C<clickhouse_types> (ClickHouse
type strings), C<clickhouse_is_num>, C<clickhouse_max_length>,
C<clickhouse_rows_fetched>, C<clickhouse_effective_bind_mode>,
C<clickhouse_exception_name>, C<clickhouse_rendered>, C<clickhouse_query_id>,
C<clickhouse_effective_format> (C<tsv>, C<rowbinary> or C<json>).

C<clickhouse_max_length> is the longest Perl string length seen for each
string-like or date column, including C<LowCardinality(String)>, enums,
C<UUID>, C<IPv4>, C<IPv6>, and the date types. Numeric columns stay 0.
Measuring them would stringify every value on a large result.

C<NAME>, C<NAME_lc>, C<NAME_uc>, C<TYPE>, C<PRECISION>, C<SCALE>, C<NULLABLE>,
C<NUM_OF_FIELDS>, and C<NUM_OF_PARAMS> are the usual DBI fields. C<TYPE> uses
the concise DBI type codes (C<SQL_INTEGER>, C<SQL_VARCHAR>, C<SQL_TIMESTAMP>,
and so on). C<RowsInCache> is the number of buffered rows not yet fetched, or
0 while streaming.

=head1 PLACEHOLDERS AND BINDING

C<?> is a placeholder outside of strings, quoted identifiers, and comments.
Bind with C<bind_param> or pass values to C<execute>. C<undef> is SQL C<NULL>
and is distinct from C<''>.

  $sth->bind_param(1, '2026-01-15', { clickhouse_type => 'Date' });
  $sth->bind_param(2, 10, { TYPE => DBI::SQL_INTEGER });
  $sth->bind_param(3, undef, { clickhouse_type => 'Nullable(Float64)' });

In client mode the driver renders a ClickHouse literal. Perl strings stay
quoted, so leading zeros survive. Perl numbers (the internal IV/NV flags, not
merely a string of digits) are sent as numbers. Array references become array
literals and hash references become C<map()> calls. Pass C<clickhouse_type>
when the column is not a string, especially for dates, decimals, and typed
arrays. An empty array with no type is C<CAST([] AS Array(String))>.

C<clickhouse_type> is checked against a type grammar. Names that contain
statement breaks, comments, or backticks are rejected.

Server mode rewrites each C<?> to C<{pN:Type}> and sends C<param_pN>. The type
comes from C<clickhouse_type>, then from the DBI C<TYPE>, then from a guess.
C<execute_array> always uses client literals, because one HTTP insert carries
many rows.

=head1 TYPE MAPPING

=over 4

=item Integers

C<Int8> through C<Int32> and C<UInt8> through C<UInt32> become Perl integers.
C<Int64> and C<UInt64> become Perl integers when they fit in a native IV/UV
(the full unsigned 64-bit range on a 64-bit Perl) and decimal strings
otherwise. Wider integers are strings.

=item Floats

C<Float64> is the JSON number. C<Float32> is that number snapped to IEEE
binary32. C<inf>, C<-inf>, and C<nan> are Perl infinities and NaN.

=item Decimals

Strings, padded to the type's scale. C<1.23> from C<Decimal(9, 4)> is
C<1.2300>.

=item Strings, enums, UUID, IPv4, IPv6

Perl Unicode strings. C<ChopBlanks> strips trailing spaces from C<String> and
C<Enum>. C<FixedString> drops trailing NUL bytes unless
C<clickhouse_keep_fixed_padding> is set.

=item Dates

C<Date>, C<Date32>, C<DateTime>, and C<DateTime64> are strings in ClickHouse's
own rendering (C<YYYY-MM-DD> and C<YYYY-MM-DD HH:MM:SS> with an optional
fraction).

=item Bool

C<1> or C<0>, not a JSON boolean object.

=item Array, Map, Tuple

An array reference, hash reference, or array reference by default.
C<clickhouse_nested> can be C<json> or C<text> instead. C<LowCardinality> and
C<Nullable> are unwrapped for the value; the original type string is still
exposed in C<clickhouse_types>.

=item NULL

SQL C<NULL> is Perl C<undef>. An empty string stays an empty string.

=back

=head1 UNICODE

The HTTP body is UTF-8. Result strings are Perl character strings. Bind
values that are character strings are encoded as UTF-8. Byte strings that
already contain UTF-8 octets should be decoded with L<Encode> before you bind
them; Perl will otherwise treat a string without the UTF-8 flag as Latin-1.

=head1 TRANSACTIONS

ClickHouse does not run the statements in this driver inside a transaction.
C<AutoCommit> is on and cannot be turned off. C<begin_work> fails for that
reason. C<commit> warns and returns true while C<AutoCommit> is on.
C<rollback> warns and returns false. Neither warning is a database error, so
C<RaiseError> does not fire.

There is no C<last_insert_id>. The method returns C<undef> and does not raise.
MergeTree tables do not allocate an insert id.

=head1 STREAMING

From 0.11 the default is on: C<execute> starts returning rows as the HTTP
body arrives, and the statement owns the connection until C<finish> or the
last fetch. To buffer the whole result first (the 0.10 default):

  my $sth = $dbh->prepare(
      'SELECT number FROM system.numbers LIMIT 1000000',
      { clickhouse_streaming => 0 },
  );

Or set C<< clickhouse_streaming => 0 >> on the database handle or C<streaming=0>
in the DSN.

Buffered C<execute> reads the whole result before it returns, and C<rows>
is the row count (or C<0E0> when the result is empty). Streaming C<execute>
returns C<-1>. C<rows> stays C<-1> until the last row has been fetched, and
then returns the total (0.02 kept C<-1>);
C<clickhouse_rows_fetched> counts rows the application has pulled.

=head2 Batch fetch

  while (my $rows = $sth->clickhouse_fetch_batch(10_000)) {
      for my $r (@$rows) { ... }   # $r is a fresh array reference
  }

C<clickhouse_fetch_batch($max)> returns up to C<$max> rows as an array of
array references (C<$max> of 0 or C<undef>: whatever the next network batch
decoded, about 1MiB of input), and C<undef> at the end or on error. It works
for buffered and streaming statements and every format, and skips DBI's
per-row field copy, so it is the fastest way to read a large result.
C<fetchall_arrayref> without a slice or C<max_rows> uses the same batches.

A streaming statement owns the connection until C<finish> or the last fetch.
Another query on the same handle fails with a message telling you to finish
the active statement. C<finish> drops the socket instead of reading a large
remainder. The next statement opens a new one. Catalog helpers
(C<table_info>, C<column_info>, ping, and the like) force streaming off
for that call. C<selectall_*> still works; it just holds the connection
for the whole fetch. If you need to start another statement mid-result,
turn streaming off or call C<finish> first.

=head1 BULK INSERT

C<execute_array> / C<execute_for_fetch> collapse a single C<INSERT ... VALUES>
whose placeholders all sit in the final parenthesised list:

  my $sth = $dbh->prepare('INSERT INTO t (id, name) VALUES (?, ?)');
  my @status;
  my $tuples = $sth->execute_array(
      { ArrayTupleStatus => \@status },
      \@ids, \@names,
  );

When the final list is exactly C<(?, ?, ...)>, 0.10 sends the tuples as
one streamed C<TabSeparated> body (one request per C<execute_array>).
Tuples whose list also holds expressions keep the 0.02 C<VALUES> chunks of
C<clickhouse_batch_size> (default 1000); earlier chunks are already visible
and there is nothing to roll back. On the first failed chunk the driver
stops pulling tuples. Each failed tuple's status entry is
C<[err, errstr, state]>.

L</clickhouse_insert> (0.10) writes C<TabSeparated> as one chunked HTTP
request per call: rows are pulled from the array or coderef and written
C<clickhouse_insert_chunk> rows (default 100000) per HTTP chunk, so memory
stays flat however many rows the coderef yields. The body is compressed
(gzip deflate level 1, or zstd level 3 when C<compression=zstd>) when
compression is on. C<clickhouse_insert_rows_per_request>
splits a call into several requests. Array, hash and boolean values are
written as ClickHouse literals; C<undef> is C<NULL>. A C<die> inside the
coderef aborts the request, and ClickHouse discards an incomplete body.
C<clickhouse_insert_format =E<gt> 'legacy'> restores the 0.02 C<JSONEachRow>
chunks.

  my $n = $dbh->clickhouse_insert(
      'observations',
      [qw(city temp_c)],
      $rows,    # array of arrayrefs, or a coderef returning them
      { types => ['String', 'Float32'] },
  );

With an empty column list, rows are hash references; the column list is
taken from the sorted keys of the first row (TSV) or the JSON field names
(legacy). Columns missing from a hash row are sent as C<NULL>; list them
explicitly if you need the column C<DEFAULT>. The return value is the number of written rows, or
C<0E0> when nothing was written. A table argument may be C<db.table> or
C<[$db, $table]>.

=head1 METADATA

C<table_info>, C<column_info>, C<primary_key_info>, and C<tables> /
C<primary_key> query C<system.tables> and C<system.columns>.

The database name is the DBI B<catalog>, the first argument, the same slot
DBD::MariaDB uses for the database. There is no schema. Pass C<undef> (or
C<''>) as the schema. A schema other than C<undef> or C<''> matches nothing
and returns zero rows, without an error. That includes the mistake of
putting the database name in the schema position:

  # mydb.events
  my $tables = $dbh->table_info('mydb', undef, 'events', 'TABLE');
  my $cols   = $dbh->column_info('mydb', undef, 'events', '%');

  # schema is the second argument; this is empty on purpose
  my $none = $dbh->table_info(undef, 'mydb', 'events');

C<foreign_key_info> returns an empty active statement: ClickHouse has no
foreign keys.

C<primary_key_info> reports the MergeTree sorting key named C<PRIMARY>.
That key does not mean "unique".

C<type_info_all> lists the common ClickHouse types against DBI type codes,
including both C<SQL_DATE> and C<SQL_TYPE_DATE> (and the timestamp pair) so
either lookup works. C<get_info> answers the usual ODBC questions: quote
character backtick (29), catalog separator C<.> (41), catalog term
C<database> (42), no schema term (39), transactions unsupported (46 =
C<SQL_TC_NONE>), identifiers case-sensitive (28). An unknown info type
returns C<undef>.

C<data_sources> lists C<dbi:ClickHouse:database=...;host=...;port=...> for
each database. Passwords are not included. On the driver handle it connects
with C<RaiseError> off and returns an empty list if the server cannot be
reached. On a database handle it uses the open connection.

=head1 ERROR HANDLING

Server failures use the ClickHouse code as C<err>, the server message as
C<errstr>, and a SQLSTATE in C<state>. C<X-ClickHouse-Exception-Code> wins
when both the header and the body carry a code. Familiar codes include
60 C<UNKNOWN_TABLE> (C<42S02>), 62 C<SYNTAX_ERROR> (C<42000>), 81
C<UNKNOWN_DATABASE> (C<3D000>), 159 C<TIMEOUT_EXCEEDED> (C<HYT00>), and
194 C<AUTHENTICATION_FAILED> (C<28000>). C<clickhouse_exception_name> holds
the symbolic name when the message has one.

Client failures use a negative C<err> so they stay true in boolean context:
C<-1> / C<08001> connect, C<-2> / C<HYT00> timeout, C<-3> / C<08S01>
protocol or a dropped connection. Other client mistakes use C<-3> and a
specific SQLSTATE such as C<42000> or C<07001>.

A peer that has already closed a keep-alive socket is that dropped
connection, not a fatal signal. Writes and C<shutdown> ignore C<SIGPIPE>
(and the socket is created with C<SO_NOSIGPIPE> where the kernel has it),
so the process is not killed. The driver reports a connection error and,
when C<clickhouse_auto_reconnect> is on, opens a new socket and retries a
write that never reached the server.

C<RaiseError>, C<PrintError>, C<HandleError>, and C<ShowErrorStatement> are
honoured by DBI. A successful call clears the previous error.

=head1 SETTINGS AND QUERY ID

Connection settings from the DSN and C<clickhouse_settings> are sent on every
request. A statement's C<clickhouse_settings> override the connection for
that statement only. The driver also sends C<default_format> and the JSON
quoting settings it needs. Put those keys in C<clickhouse_settings> only when
you mean to override the decoder, and prefer C<clickhouse_raw> plus an
explicit C<FORMAT> for anything else.

C<clickhouse_query_id> on a statement becomes ClickHouse's C<query_id>.
Omit it and the driver generates a UUID. The id that comes back is stored on
the statement and, for ordinary statements, on the database handle.

=head1 MIGRATING FROM clickhouse-client

  # shell
  open my $fh, '-|', 'clickhouse-client', '--database', 'default',
      '--query', $sql;

  # library
  my $dbh = DBI->connect('dbi:ClickHouse:database=default;host=localhost',
      $user, $password, { RaiseError => 1 });
  my $sth = $dbh->prepare($sql);
  $sth->execute(@bind);
  while (my $row = $sth->fetchrow_hashref) { ... }

Keep piping CSV at the client for multi-gigabyte loads. Use placeholders
instead of interpolating values into C<--query>. C<do> returns the number of
written rows for inserts (or C<0E0> when that number is zero) rather than a
shell exit code.

=head1 MIGRATING FROM DBD::MariaDB

The call pattern is the same: C<connect>, C<prepare>, C<execute>, C<fetch>,
C<do>, C<selectall_arrayref>, C<raise error>, C<quote>, C<quote_identifier>.
The differences that matter:

=over 4

=item * C<mariadb_server_prepare> corresponds to C<clickhouse_bind_mode =E<gt> 'server'>. Both drivers emulate prepares in the client by default.

=item * C<mariadb_use_result> corresponds to C<clickhouse_streaming>. Both report C<rows> of C<-1> and block other statements on the handle until the result is finished.

=item * Compression and connect/read/write timeouts exist in both drivers (C<clickhouse_compression>, C<clickhouse_connect_timeout>, C<clickhouse_read_timeout>, C<clickhouse_write_timeout>).

=item * C<clickhouse_auto_reconnect> defaults on, but a request that already reached the server is not sent again. MariaDB's reconnect has a similar "do not retry a write" hazard; this driver refuses the retry instead of guessing.

=item * There is no insert id, no multi-statement strings, no C<LOAD DATA>, and no Unix-socket DSN. Quote with backslash escapes, not by doubling quotes. Identifiers use backticks.

=item * C<clickhouse_types> and C<clickhouse_is_num> are the column type metadata. C<clickhouse_summary> replaces the habit of parsing C<clickhouse-client> progress lines.

=back

=head1 LIMITATIONS

=over 4

=item * No transactions, no savepoints, no C<last_insert_id>, no multi-statement text, no server-side cursor beyond streaming the HTTP body.

=item * C<prepare> does not round-trip to the server, so a bad table name is reported at C<execute>.

=item * Streaming C<rows> is C<-1> until the last row has been fetched. The summary on a streaming response can be incomplete because the driver does not set C<wait_end_of_query> for that mode.

=item * A streamed L</clickhouse_insert> larger than the server's C<max_insert_block_size> (about 1M rows by default) may commit earlier blocks before a later row fails to parse. Use C<clickhouse_insert_rows_per_request> or C<insert_format=legacy> if you need smaller units of failure, and C<insert_deduplication_token> or a staging table if you need all-or-nothing.

=item * C<rowbinary> does not decode Int128/Int256/UInt128/UInt256, Decimal wider than 18 digits, IPv6, or composite types; those results are re-run as C<tsv> or C<json> (one extra round trip per statement handle).

=item * A streaming statement holds the connection.

=item * RowBinary decoding of 64-bit integers (Int64, UInt64, DateTime64, Decimal64) needs a perl with 64-bit integers, and RowBinary decoding of C<DateTime>/C<DateTime64> in a non-UTC zone needs a host that can really convert to that zone: C<POSIX::tzset> (not available on Windows) and a C library that applies the zone. The driver checks this by converting a known winter and a known summer instant and comparing the result against both UTC C<(0, 0)> and the host's fallback offsets for an unrecognized zone (probed once via C<No/Such_Zone>). Named zones such as C<America/Chicago> need the system zoneinfo database, and POSIX TZ rule strings (for example C<CST6CDT,M3.2.0,M11.1.0>) are ignored by some C libraries (Windows, Haiku, and Android Bionic, where unrecognized zones fall back to the device's non-UTC local timezone rather than UTC). When a zone cannot be distinguished from UTC or the host fallback pair, RowBinary declines and the statement is re-run as C<tsv> (or C<json>), where the server formats the values, so results stay correct at the cost of one extra round trip.


=item * C<execute_array> chunks are durable as soon as each request succeeds.

=item * Binary C<String> values that are not UTF-8 are not preserved by C<json>; ClickHouse's JSON output replaces them. C<tsv> and C<rowbinary> return them as byte strings.

=item * C<Float32> is recovered by snapping the decimal JSON number, not by reading the original bits. Values that survive C<toFloat32> match; a number that was not a binary32 to begin with is the nearest binary32.

=item * Decimals and integers wider than the native Perl integer are strings.

=item * Server-side parameters are limited to about 32KiB in the URL, then the driver switches to client substitution for that call.

=item * One HTTP session runs one statement at a time. Do not share a connected handle across ithreads. After C<fork>, call C<clickhouse_reset_connection> in the child before the next query.

=item * C<primary_key_info> is the MergeTree key, not a uniqueness constraint.

=back

=head1 METHODS

=head2 clickhouse_insert

  $written = $dbh->clickhouse_insert($table, \@columns, $rows_or_code, \%attr);

Described in L</BULK INSERT>. C<\%attr> accepts C<types>,
C<clickhouse_settings>, C<clickhouse_query_id>, C<clickhouse_insert_chunk>,
C<clickhouse_insert_format>, and C<clickhouse_insert_rows_per_request>.

=head2 clickhouse_fetch_batch

  $rows = $sth->clickhouse_fetch_batch($max);

Described in L</Batch fetch>.

=head2 clickhouse_reset_connection

  $dbh->clickhouse_reset_connection;

Closes the keep-alive socket. The next statement connects again.

=head1 INSTALLATION

On a Mac, Homebrew Perl is the practical interpreter. The system Perl is
often missing or older than 5.16.

  brew install perl
  brew install cpanminus   # or: curl -L https://cpanmin.us | perl - App::cpanminus

  cpanm DBI Cpanel::JSON::XS
  cpanm DBD::ClickHouse

From a checkout of this distribution:

  perl Makefile.PL
  make
  make test
  make install

  # or
  cpanm .

C<cpanm DBI> compiles DBI, so the Xcode command-line tools need to be
present. Installing DBD::ClickHouse after that is pure Perl. For TLS:

  cpanm IO::Socket::SSL

=head1 TESTING

Unit tests always run. Live tests run only when a server is reachable:

  export DBD_CLICKHOUSE_TEST_DSN='dbi:ClickHouse:database=default;host=127.0.0.1;port=8123'
  export DBD_CLICKHOUSE_TEST_USER=default
  export DBD_CLICKHOUSE_TEST_PASSWORD=...
  # or: export DBD_CLICKHOUSE_TEST_CLIENT_CONFIG=1  (~/.clickhouse-client/config.xml)
  prove -lr t

Without C<DBD_CLICKHOUSE_TEST_DSN> the live scripts skip. They create
scratch tables named
C<E<lt>dbE<gt>.E<lt>prefixE<gt>_E<lt>pidE<gt>_E<lt>timeE<gt>_E<lt>nE<gt>>
and drop them at the end or on INT/TERM; they never touch any other table.
C<DBD_CLICKHOUSE_TEST_DB> selects the database (otherwise the DSN
C<database=> key, or C<default>). C<DBD_CLICKHOUSE_TEST_PREFIX> sets the
table-name prefix (default C<DBD_CH_Test>). C<DBD_CLICKHOUSE_JSON> may be
C<PP>, C<XS>, or C<Cpanel> to force a decoder. An unknown or missing choice
falls back to L<JSON::PP>.

=head1 EXAMPLES

Select rows into hashes:

  my $rows = $dbh->selectall_arrayref(
      'SELECT city, temp_c FROM observations WHERE day = ?',
      { Slice => {} }, '2026-01-15');

Streaming read of a large result, one batch at a time:

  my $sth = $dbh->prepare('SELECT * FROM observations');
  $sth->execute;
  while (my $batch = $sth->clickhouse_fetch_batch(0)) {
      process_row($_) for @$batch;
  }

Batch insert (one streamed HTTP request):

  $dbh->clickhouse_insert('observations', [qw(city temp_c)],
      [ ['Seattle', 11.5], ['Austin', 24.0] ]);

DDL:

  $dbh->do('CREATE TABLE IF NOT EXISTS observations
            (day Date, city String, temp_c Float32)
            ENGINE = MergeTree ORDER BY (day, city)');

=head1 AUTHOR

Mike Schienle E<lt>mgs@customvisuals.comE<gt> (PAUSE ID MSCHIENLE).

=head1 COPYRIGHT AND LICENSE

Copyright (C) 2026 by Mike Schienle

This is free software; you can redistribute it and/or modify it under
the same terms as the Perl 5 programming language system itself.

=head1 SEE ALSO

L<DBI>, L<DBD::MariaDB>, the ClickHouse HTTP interface documentation.

=cut
