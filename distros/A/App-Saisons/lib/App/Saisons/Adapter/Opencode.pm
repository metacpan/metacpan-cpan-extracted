package App::Saisons::Adapter::Opencode;
use strict;
use warnings;
use App::Saisons ();
use JSON::PP ();
use POSIX qw();
use Encode qw(decode);
use App::Saisons::Launcher ();
use App::Saisons::Transfer ();
use App::Saisons::Fork ();
use IPC::Open3 ();
sub new { bless {}, shift }
sub name      { 'opencode' }
sub key       { 'opencode' }
sub tag       { "\x{2395} Opc" }
sub tag_color { 'bold magenta' }

my %WHICH;

# The program $name on PATH, or ''
sub _which {
    my ($name) = @_;
    return $WHICH{$name} //= do {
        my ($p) = grep { -x $_ && !-d $_ } map { "$_/$name" } grep { length } split /:/, ($ENV{PATH} // '');
        $p // '';
    };
}
sub _sqlite3 { _which('sqlite3') }

sub _db_path {
    my $data_home = $ENV{XDG_DATA_HOME} || "$ENV{HOME}/.local/share";
    return "$data_home/opencode/opencode.db";
}

sub _q {
    my ($s) = @_;
    $s =~ s/'/''/g if defined $s;
    return $s // '';
}

sub _sqlite_out {
    my ($self, $sql, $db) = @_;
    $db //= _db_path();
    my $exe = _sqlite3() or return undef;
    return undef unless -f $db;
    my $cmd = join(' ', map(App::Saisons::Launcher::shell_quote($_), $exe), '-readonly', '-json',
                   map(App::Saisons::Launcher::shell_quote($_), $db, $sql)) . ' 2>/dev/null';
    my $out = `$cmd`;
    return undef unless $? == 0 && defined $out;
    my $rows = eval { JSON::PP::decode_json($out) };
    return $rows // [];
}

sub _sqlite_exec {
    my ($self, $sql) = @_;
    return 0 unless -f _db_path();
    my ($ok) = $self->_sqlite_try($sql);
    App::Saisons::forget_parse(_db_path());
    return $ok;
}

# Runs an SQL script (fed on stdin, so its length is not limited by the
# command line) and stops at the first error. Returns (ok, output).
sub _sqlite_try {
    my ($self, $sql, $db) = @_;
    $db //= _db_path();
    my $exe = _sqlite3() or return (0, 'sqlite3 is not installed');
    my ($in, $out);
    my $pid = eval { IPC::Open3::open3($in, $out, undef, $exe, $db) }
        or return (0, "Cannot run sqlite3: $@");
    binmode $in, ':utf8';
    print $in ".bail on\n.timeout 5000\n$sql\n";   # wait while opencode holds a lock
    close $in;
    my $output = do { local $/; <$out> } // '';
    waitpid $pid, 0;
    return ($? == 0, $output);
}

sub _session_title {
    my ($row) = @_;
    my $title = $row->{title} // '';
    return $title if length($title) && $title !~ /\ANew session - /;
    my $text = _first_text($row->{first_hex});
    return $text if length $text;
    return '(no title)';
}

sub _first_text {
    my ($hex) = @_;
    return '' unless defined $hex && length $hex;
    my $text;
    {
        no warnings 'utf8';
        $text = decode('UTF-8', pack('H*', $hex), Encode::FB_DEFAULT);
    }
    $text =~ s/\s+/ /g;
    $text =~ s/\A\s+//;
    $text =~ s/\s+\z//;
    $text = substr($text, 0, 79) . "\x{2026}" if length($text) > 80;
    return $text;
}

# opencode 2 keeps sessions in session_v2 and their messages in
# session_message; opencode 1 used session, message and part.
sub _has_table {
    my ($self, $db, $name) = @_;
    my $rows = $self->_sqlite_out(
        "SELECT name AS name FROM sqlite_master WHERE type = 'table' AND name = '" . _q($name) . "'", $db);
    return $rows && @$rows ? 1 : 0;
}
sub _is_v2 { my ($self, $db) = @_; return $self->_has_table($db, 'session_v2') }
sub _session_table { my ($self, $db) = @_; return $self->_is_v2($db) ? 'session_v2' : 'session' }

sub _v1_sessions_sql {
    my ($where) = @_;
    return "SELECT s.id AS id, s.directory AS dir, s.title AS title, s.time_created AS created_ms, s.time_updated AS updated_ms, "
         . "COALESCE((SELECT SUM(LENGTH(d.data)) FROM ( SELECT data FROM message WHERE session_id = s.id UNION ALL SELECT data FROM part WHERE session_id = s.id ) d), 0) AS bytes, "
         . "hex((SELECT json_extract(p.data, '\$.text') FROM part p JOIN message m ON m.id = p.message_id WHERE p.session_id = s.id AND json_valid(p.data) AND json_extract(p.data, '\$.type') = 'text' AND json_valid(m.data) AND json_extract(m.data, '\$.role') = 'user' ORDER BY p.time_created, p.id LIMIT 1)) AS first_hex, NULL AS fork_of "
         . "FROM session s WHERE s.time_archived IS NULL$where";
}
sub _v2_sessions_sql {
    return "SELECT s.id AS id, s.directory AS dir, s.title AS title, s.time_created AS created_ms, s.time_updated AS updated_ms, "
         . "COALESCE((SELECT SUM(LENGTH(d.data)) FROM ( SELECT data FROM session_message WHERE session_id = s.id UNION ALL SELECT data FROM session_part WHERE session_id = s.id ) d), 0) AS bytes, "
         . "hex((SELECT json_extract(m.data, '\$.text') FROM session_message m WHERE m.session_id = s.id AND m.type = 'user' AND json_valid(m.data) ORDER BY m.seq LIMIT 1)) AS first_hex, s.fork_session_id AS fork_of "
         . "FROM session_v2 s WHERE s.time_archived IS NULL";
}
# On opencode 2 this also lists opencode 1 sessions it has not converted yet
sub _sessions_sql {
    my ($self, $db) = @_;
    return _v1_sessions_sql('') unless $self->_is_v2($db);
    return _v2_sessions_sql() unless $self->_has_table($db, 'session');
    return _v2_sessions_sql() . ' UNION ALL ' . _v1_sessions_sql(' AND s.id NOT IN (SELECT id FROM session_v2)');
}
sub find_sessions {
    my ($self) = @_;
    my $db = _db_path();
    my ($rows) = App::Saisons::cached_parse($db, sub { $self->_sqlite_out($self->_sessions_sql($db)) }, "$db-wal");
    return () unless $rows;
    my @sessions;
    for my $row (@$rows) {
        next unless $row->{id};
        my $ms   = $row->{updated_ms} || $row->{created_ms} || 0;
        my $epoch = int($ms / 1000);
        push @sessions, {
            id       => $row->{id},
            title    => _session_title($row),
            date     => POSIX::strftime('%Y-%m-%dT%H:%M:%S', gmtime($epoch)),
            epoch    => $epoch,
            cwd      => length($row->{dir} // '') ? $row->{dir} : $ENV{HOME},
            project  => length($row->{dir} // '') ? $row->{dir} : $ENV{HOME},
            _file    => _db_path(),
            _size    => int($row->{bytes} || 0),
            fork_of  => $row->{fork_of},
            _adapter => $self,
        };
    }
    return @sessions;
}
sub running {
    my %running;
    for my $args (`ps -eo args 2>/dev/null`) {
        $running{$1} = 1 if $args =~ /\bopencode\s+.*--session[= ](\S+)/;
    }
    return %running;
}
sub launch {
    my ($self, $sessions, $launcher) = @_;
    for my $s (@$sessions) {
        my $cmd = "cd \Q$s->{cwd}\E && opencode --session \Q$s->{id}\E";
        App::Saisons::Launcher::launch_cmd($cmd, $s->{cwd}, $launcher, $s->{title});
    }
}
# opencode 2 forks a session itself, recording where the fork came from. A
# move to another folder is queued, and happens when the fork is opened.
sub fork_session {
    my ($self, $session, $cwd) = @_;
    die "Forking opencode sessions needs opencode 2.\n" unless $self->_is_v2(_db_path());
    my $fork = _api('session.fork', $session->{id}, {});
    my $id   = $fork->{id} or die "opencode did not say which session the fork is\n";
    _api('session.move', $id, { directory => $cwd }) unless App::Saisons::same_dir($cwd, $session->{cwd});
    App::Saisons::forget_parse(_db_path());
    return { %$session, id => $id, cwd => $cwd, project => $cwd,
             title => $fork->{title} // $session->{title}, fork_of => $session->{id} };
}
# Calls the opencode server's $operation on session $id; returns its data
sub _api {
    my ($operation, $id, $body) = @_;
    my $exe = _which('opencode') or die "opencode is not on PATH\n";
    my ($ok, $out) = eval {
        local $SIG{ALRM} = sub { die "opencode did not answer within a minute\n" };
        alarm 60;
        my @r = App::Saisons::Fork::_run($exe, 'api', '--param', "sessionID=$id",
                                         '-d', JSON::PP::encode_json($body), $operation);
        alarm 0;
        @r;
    };
    alarm 0;
    die $@ if $@;
    die "opencode $operation failed: $out\n" unless $ok;
    return {} unless length $out;
    my $reply = eval { JSON::PP::decode_json($out) } or die "opencode $operation gave an unexpected answer: $out\n";
    return $reply->{data} // {};
}
# Removes the session's rows from every table that has them, in either layout
sub delete_session {
    my ($self, $session) = @_;
    my $db = _db_path();
    my $id = _q($session->{id});
    return $self->_sqlite_exec(
        join '', (map { qq{DELETE FROM "$_" WHERE session_id = '$id';\n} } $self->_session_tables($db)),
                 (map { qq{DELETE FROM "$_" WHERE id = '$id';\n} } grep { $self->_has_table($db, $_) } qw(session session_v2))
    );
}
sub load_messages {
    my ($self, $session) = @_;
    my $sid = _q($session->{id});
    my $decode = sub { my $o = eval { App::Saisons::decode_json_line($_[0]) }; ref $o eq 'HASH' ? $o : undef };
    my (%parts, @messages);
    # opencode 1 sessions waiting in an opencode 2 database still use the old tables
    my $in_v2 = $self->_is_v2(_db_path())
        && @{ $self->_sqlite_out("SELECT id AS id FROM session_v2 WHERE id = '$sid'") // [] };
    if ($in_v2) {
        # the message's data holds its content, unless opencode was set to
        # write assistant parts as session_part rows
        my $msgs = $self->_sqlite_out(
            "SELECT id AS id, type AS type, data AS data FROM session_message WHERE session_id = '$sid' ORDER BY seq"
        ) // [];
        for my $p (@{ $self->_sqlite_out(
            "SELECT message_id AS mid, data AS data FROM session_part WHERE session_id = '$sid' ORDER BY message_id, ordinal"
        ) // [] }) {
            my $obj = $decode->($p->{data}) or next;
            push @{ $parts{ $p->{mid} } }, $obj;
        }
        for my $m (@$msgs) {
            my $obj = $decode->($m->{data}) or next;
            my $text = $m->{type} eq 'user'      ? ($obj->{text} // '')
                     : $m->{type} eq 'assistant' ? join('', map { $_->{text} // '' } grep { ($_->{type} // '') eq 'text' }
                                                       @{ $obj->{content} || $parts{ $m->{id} } || [] })
                     :                             '';
            push @messages, { role => $m->{type}, text => $text } if length $text;
        }
        return @messages;
    }
    my $msgs = $self->_sqlite_out(
        "SELECT id AS id, data AS data FROM message "
      . "WHERE session_id = '$sid' ORDER BY time_created, id"
    ) or return ();
    my $part_rows = $self->_sqlite_out(
        "SELECT message_id AS mid, data AS data FROM part "
      . "WHERE session_id = '$sid' ORDER BY time_created, id"
    ) or return ();
    my %text_of;
    for my $p (@$part_rows) {
        my $obj = $decode->($p->{data}) or next;
        next unless ($obj->{type} // '') eq 'text';
        $text_of{ $p->{mid} } .= ($obj->{text} // '');
    }
    for my $m (@$msgs) {
        my $obj = $decode->($m->{data}) or next;
        my $role = $obj->{role} // '';
        next unless $role eq 'user' || $role eq 'assistant';
        my $text = $text_of{ $m->{id} } // '';
        push @messages, { role => $role, text => $text } if length $text;
    }
    return @messages;
}
# Tables holding per-session rows; message before part, as part refers to it.
sub _session_tables {
    my ($self, $db) = @_;
    my $rows = $self->_sqlite_out(
        "SELECT m.name AS name FROM sqlite_master m JOIN pragma_table_info(m.name) p "
      . "WHERE m.type = 'table' AND p.name = 'session_id'", $db) // [];
    my %rank = (message => 0, part => 1);
    return sort { ($rank{$a} // 2) <=> ($rank{$b} // 2) || $a cmp $b } map { $_->{name} } @$rows;
}
sub _columns {
    my ($self, $db, $table) = @_;
    my $rows = $self->_sqlite_out("SELECT name AS name FROM pragma_table_info('" . _q($table) . "')", $db) // [];
    return map { $_->{name} } @$rows;
}
sub _in_list { join ',', map { "'" . _q($_) . "'" } @_ }
# Writes the sessions, their child sessions, their projects and every row
# that belongs to them into a small database of the same shape.
sub export_sessions {
    my ($self, $sessions, $dir) = @_;
    my $src = _db_path();
    my $st  = $self->_session_table($src);
    my $ids = join ',', map { "('" . _q($_->{id}) . "')" } @$sessions;
    my $sql = "ATTACH '" . _q($src) . "' AS src;\n"
      . "CREATE TEMP TABLE ids AS WITH RECURSIVE t(id) AS (VALUES $ids "
      . "UNION SELECT s.id FROM src.$st s JOIN t ON s.parent_id = t.id) SELECT id FROM t;\n"
      . "CREATE TABLE $st AS SELECT * FROM src.$st WHERE id IN (SELECT id FROM ids);\n"
      . "CREATE TABLE project AS SELECT * FROM src.project WHERE id IN (SELECT project_id FROM $st);\n"
      . join '', map {
            qq{CREATE TABLE "$_" AS SELECT * FROM src."$_" WHERE session_id IN (SELECT id FROM ids);\n}
        } $self->_session_tables($src);
    my ($ok, $err) = $self->_sqlite_try($sql, "$dir/sessions.db");
    die "opencode export failed: $err\n" unless $ok;
    return map { App::Saisons::Transfer::entry($_, db => 'sessions.db') } @$sessions;
}
# Merges the bundle's rows into the local database. Sessions already here
# are left alone; projects already here keep their local settings.
#
# Sessions from opencode 1 go into opencode 2 the way opencode 2 itself takes
# over an old database: as opencode 1 tables, which it converts on its next
# start. Its migration state is set so that it runs again for them, without
# the first run's clearing of the event log.
sub import_sessions {
    my ($self, $entries, $dir, $map) = @_;
    my $db     = _db_path();
    my $bundle = "$dir/sessions.db";
    my $fail   = sub { my ($msg) = @_; map { App::Saisons::Transfer::result($_, 'error', $msg) } @$entries };
    return $fail->('sqlite3 is not installed') unless _sqlite3();
    return $fail->("no opencode database at $db; start opencode once, then import again") unless -f $db;
    my $st       = $self->_session_table($bundle);
    my $local_v2 = $self->_is_v2($db);
    return $fail->('these sessions come from a newer opencode; upgrade opencode here, then import again')
        if $st eq 'session_v2' && !$local_v2;
    my $convert = $local_v2 && $st eq 'session';
    my $had_v1  = $self->_has_table($db, 'session');
    my $here_sql = join ' UNION ', map { "SELECT id FROM main.$_" }
                   grep { $self->_has_table($db, $_) } qw(session session_v2);
    my $here_rows = length $here_sql ? $self->_sqlite_out(
        "SELECT id AS id FROM ($here_sql) WHERE id IN (" . _in_list(map { $_->{id} } @$entries) . ')') : [];
    my %here = map { $_->{id} => 1 } @{ $here_rows // [] };

    my ($ok, $err) = $self->_sqlite_try($self->_rewrite_paths_sql($bundle, $map, $st), $bundle);
    return $fail->("rewriting paths failed: $err") unless $ok;

    # converting: only the opencode 1 tables its migration reads, created as needed
    my @tables = $convert ? qw(message part) : $self->_session_tables($bundle);
    my %local  = map { $_ => 1 } $convert ? @tables : $self->_session_tables($db);
    my $create = $convert
        ? join '', map { qq{CREATE TABLE IF NOT EXISTS main."$_" AS SELECT * FROM x."$_" WHERE 0;\n} } $st, @tables
        : '';
    $here_sql ||= "SELECT id FROM main.$st";
    my $copy = sub {
        my ($table) = @_;
        my %has = map { $_ => 1 } $self->_columns($db, $table);
        %has = map { $_ => 1 } $self->_columns($bundle, $table) if !%has;   # created in this script
        my $cols = join ', ', map { qq{"$_"} } grep { $has{$_} } $self->_columns($bundle, $table);
        return qq{INSERT OR IGNORE INTO main."$table" ($cols) SELECT $cols FROM x."$table";\n};
    };
    my $sql = "ATTACH '" . _q($bundle) . "' AS x;\nBEGIN;\n"
      . $create
      . join('', map { qq{DELETE FROM x."$_" WHERE session_id IN ($here_sql);\n} } @tables)
      . "DELETE FROM x.$st WHERE id IN ($here_sql);\n"
      . $copy->('project')
      . $copy->($st)
      . join('', map { $copy->($_) } grep { $local{$_} } @tables)
      . ($convert ? _rerun_migration_sql($had_v1) : '')
      . "COMMIT;\n";
    ($ok, $err) = $self->_sqlite_try($sql);
    App::Saisons::forget_parse($db);
    return $fail->("import failed: $err") unless $ok;
    my $note = $convert ? 'opencode converts them on its next start; restart it with: opencode service restart' : undef;
    return map { App::Saisons::Transfer::result($_, $here{ $_->{id} } ? 'exists' : 'imported', $here{ $_->{id} } ? undef : $note) }
           @$entries;
}
# opencode 2 converts opencode 1 sessions while its "migration.v1-v2" state
# is not "completed". A first run (no state) also clears the event log, which
# only suits a database that held nothing but opencode 1 data; so when the
# opencode 1 tables are new, the state is set to an already started run.
sub _rerun_migration_sql {
    my ($had_v1) = @_;
    my $now   = int(time * 1000);
    my $value = q{'{"phase":"sessions"}'};
    my $done  = sub { "json_extract($_[0], '\$.phase') = 'completed'" };
    return $had_v1
        ? "UPDATE kv SET value = $value, time_updated = $now WHERE key = 'migration.v1-v2' AND " . $done->('value') . ";\n"
        : "INSERT INTO kv (key, value, time_created, time_updated) VALUES ('migration.v1-v2', $value, $now, $now) "
        . "ON CONFLICT(key) DO UPDATE SET value = excluded.value, time_updated = excluded.time_updated WHERE " . $done->('kv.value') . ";\n";
}
# SQL that maps session directories and project worktrees in the bundle,
# then recomputes each session's path relative to its project.
sub _rewrite_paths_sql {
    my ($self, $bundle, $map, $st) = @_;
    $st //= 'session';
    my $sql = '';
    for ([$st => 'directory'], [project => 'worktree']) {
        my ($table, $col) = @$_;
        my $rows = $self->_sqlite_out("SELECT DISTINCT $col AS p FROM $table", $bundle) // [];
        for my $old (map { $_->{p} } @$rows) {
            my $new = $map->($old);
            next if !defined $old || $new eq $old;
            $sql .= "UPDATE $table SET $col = '" . _q($new) . "' WHERE $col = '" . _q($old) . "';\n";
        }
    }
    return 'SELECT 1;' unless length $sql;
    my $within = "p.worktree = $st.directory OR p.worktree = '/' "
               . "OR substr($st.directory, 1, length(p.worktree) + 1) = p.worktree || '/'";
    return $sql
      . "UPDATE $st SET path = (SELECT CASE WHEN p.worktree = $st.directory THEN '' "
      . "WHEN p.worktree = '/' THEN substr($st.directory, 2) "
      . "ELSE substr($st.directory, length(p.worktree) + 2) END "
      . "FROM project p WHERE p.id = $st.project_id) "
      . "WHERE path IS NOT NULL AND EXISTS (SELECT 1 FROM project p WHERE p.id = $st.project_id AND ($within));\n";
}
1;
