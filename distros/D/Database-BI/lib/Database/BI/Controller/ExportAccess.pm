package Database::BI::Controller::ExportAccess;

use strict;
use warnings;

our $VERSION = '0.028.0';

use Mojo::Base 'Database::BI::Controller::Dashboard', -strict, -signatures;

use Carp		qw(croak carp);
use Cwd			qw(realpath);
use List::Util		qw(all min max sum);
use CGI::Info;
use CGI::Lingua;
use Database::BI::I18N ();
use Unicode::Normalize ();
use Database::BI::Tutorial;
use Database::BI::Util;
use Mojo::File;
use Mojo::JSON		qw(encode_json decode_json from_json to_json);
use Mojo::Parameters;
use Mojo::URL;
use Encode ();
use Mojo::Transaction::HTTP ();
use Database::BI::Alert ();
use Mojo::Util		qw(url_escape encode xml_escape secure_compare);
use Digest::SHA		qw(hmac_sha256_hex);
use Scalar::Util ();
use Database::BI::Password ();
use File::Path		qw(remove_tree);
use File::Spec;
use Fcntl		qw(:flock);
use File::Temp		qw(tempfile tempdir);
use Time::HiRes		();
use Readonly;
use Sub::Protected;

# Shared with the base class by alias: one value, one definition.
our ($EXT_RE);
BEGIN {
	no warnings 'once';
	*EXT_RE = \$Database::BI::Controller::Dashboard::EXT_RE;
}

# Use \z (absolute end-of-string) not $ (which permits a trailing \n before \z).
# A query param decoded from "file.csv%0A" has basename "sales.csv\n"; without \z
# that passes the extension guard and reaches realpath with an embedded newline.
# Text formats an upload may be converted from another encoding (XML names its
# own; the rest are binary).
Readonly my $TEXT_EXT_RE   => qr/\.(?:csv|tsv|psv|json|jsonl|ndjson)\z/i;

# Maximum accepted upload body size.  Enforced both here (application layer)
# and via Mojolicious max_request_size (transport layer) set in startup().
# Must match $MAX_REQUEST_SIZE in BI.pm.
Readonly my $MAX_UPLOAD_MIB      => 50;

Readonly my $MAX_UPLOAD_BYTES    => $MAX_UPLOAD_MIB * 1_048_576;

# Wrong passwords per application (a test runs several) and remote address:
# epoch seconds of each, newest last.
my %LOGIN_FAILURES;

Readonly my $LOGIN_WINDOW   => 15 * 60;

Readonly my $LOGIN_ATTEMPTS => 10;

# request_refusal($c) -> $message | undef
#
# Purpose: Refuse a request that a hostile web page made through the reader's
#          browser.  The application has no login, so whatever can reach it
#          can write files (POST /export) and read any file (/open); listening
#          on 127.0.0.1 keeps other machines out but not other sites' pages.
# Entry:   A controller of the application, before dispatch.
# Exit:    The refusal message, or undef to let the request through.
#
# Three checks:
#   * No password, so only this machine: a request from an address that is
#     not loopback (as a trusted proxy reports it) is refused.
#   * DNS rebinding.  A page on evil.example whose name is made to resolve to
#     127.0.0.1 is the same origin as this server to the browser, so it can
#     read the replies too.  It still names its own host, so the Host must be
#     localhost, *.localhost, an IP address, or a name in config allowed_hosts
#     (['*'] lets every name in).  Behind a trusted reverse proxy, whose Host is
#     whatever the proxy sends, only allowed_hosts is checked, when it is set.
#   * Cross-site writes.  A form POST from another site needs no preflight.
#     For any method but GET, HEAD and OPTIONS, Sec-Fetch-Site (set by the
#     browser, not the page) must be same-origin or none; without it, an
#     Origin must name this host and port.  A request with neither is a
#     script or an old browser, and is let through: it is not a page of
#     another site acting with the reader's browser.
sub request_refusal {
	my ($c) = @_;
	my $req = $c->req;

	# With no password, only this machine.  Startup already refuses to listen
	# anywhere else, but a reverse proxy on this machine can still bring other
	# machines' requests in; trusted, it names them in X-Forwarded-For, which
	# is what remote_address then reads.  A Unix socket has no address, and is
	# this machine.
	my $hash = $c->app->config('password_hash');
	unless (defined $hash && length $hash) {
		my $from = $c->tx->remote_address // '';
		return Database::BI::Controller::Dashboard::_message_text('error_remote_needs_password')
			unless $from eq '' || $from =~ /\A(?:::ffff:)?127\./i || $from eq '::1';
	}

	my $host = lc($req->url->to_abs->host // '');
	if (length $host) {
		my $allowed = $c->app->config('allowed_hosts');
		my @allowed = ref($allowed) eq 'ARRAY' ? map { lc } grep { defined && !ref } @{$allowed} : ();
		my $listed  = grep { $_ eq '*' || $_ eq $host || (/\A\*(\..+)\z/ && substr($host, -length $1) eq $1) } @allowed;
		my $local   = $host eq 'localhost' || $host =~ /\.localhost\z/
			|| $host =~ /\A\d{1,3}(?:\.\d{1,3}){3}\z/ || $host =~ /[:\[]/;
		my $ok = $req->reverse_proxy ? (!@allowed || $listed) : ($local || $listed);
		return sprintf(Database::BI::Controller::Dashboard::_message_text('error_host_refused'), $host) unless $ok;
	}

	return if $req->method =~ /\A(?:GET|HEAD|OPTIONS)\z/;

	my $headers = $req->headers;
	my $site    = lc($headers->header('Sec-Fetch-Site') // '');
	if (length $site) {
		return if $site eq 'same-origin' || $site eq 'none';
		return sprintf(Database::BI::Controller::Dashboard::_message_text('error_cross_site'), $site);
	}
	my $origin = $headers->origin;
	return unless defined $origin;
	my $from = lc(Mojo::URL->new($origin)->host_port // '');
	my $to   = lc($req->url->to_abs->host_port // '');
	my $fwd  = $req->reverse_proxy ? lc($headers->header('X-Forwarded-Host') // '') : '';
	return if length($from) && ($from eq $to || (length($fwd) && $from eq $fwd));
	return sprintf(Database::BI::Controller::Dashboard::_message_text('error_cross_site'), $origin);
}

# _login_mark($self, $hash) -> $mark
#
# What a logged-in session holds: not the hash, which the readable cookie
# would hand to anyone who saw it, but an HMAC of it keyed by the secret.
sub _login_mark ($self, $hash) {
	return Digest::SHA::hmac_sha256_hex($hash, $self->app->secrets->[0]);
}

# _login_return($value) -> $path
#
# Where to go after logging in: a path on this site, never another site
# (//evil.example and /\evil.example are other sites to a browser).
sub _login_return {
	my ($value) = @_;
	return '/' unless defined $value && $value =~ m{\A/(?![/\\])} && $value !~ /[\x00-\x20\x7f\\]/;
	return '/' if $value =~ m{\A/log(?:in|out)\b};
	return $value;
}

# _login_hash($self) -> $hash | undef
sub _login_hash ($self) {
	my $hash = $self->app->config('password_hash');
	return (defined $hash && length $hash) ? $hash : undef;
}

sub _logged_in ($self) {
	my $hash = _login_hash($self) // return 1;
	return secure_compare($self->session('login') // '', _login_mark($self, $hash)) ? 1 : 0;
}

sub require_login ($self) {
	return 1 unless defined _login_hash($self);
	if (_logged_in($self)) {
		$self->stash(logged_in => 1);
		return 1;
	}

	my $req = $self->req;
	$self->stash(buffer => 0);
	if ($req->method =~ /\A(?:GET|HEAD)\z/ && ($req->headers->accept // '') =~ m{text/html}
			&& $req->url->path->to_string !~ m{\A/api/}) {
		my $url = Mojo::URL->new('/login')->query(return => $req->url->path_query);
		$self->redirect_to($url);
		return undef;
	}
	$self->render(json => { error => Database::BI::Controller::Dashboard::_message_text('error_login_required') }, status => 401);
	return undef;
}

sub _render_login ($self, %args) {
	my ($platform, $language) = $self->_resolve_template;
	$self->stash(buffer => 0);
	return $self->render(
		template    => "$platform/$language/login",
		handler     => 'tt',
		format      => 'html',
		title       => 'Log in',
		language    => $language,
		return_to   => _login_return(scalar $self->param('return')),
		login_error => $args{error} // '',
		login_off   => $args{login_off} ? 1 : 0,
		status      => $args{status} // 200,
	);
}

sub login_form ($self) {
	# With no password set the page says so, rather than offering a form that
	# could never succeed.
	return _render_login($self, login_off => 1) unless defined _login_hash($self);
	return $self->redirect_to(_login_return(scalar $self->param('return'))) if _logged_in($self);
	return _render_login($self);
}

sub login ($self) {
	my $hash = _login_hash($self);
	return $self->redirect_to('/') unless defined $hash;

	my $who      = $self->tx->remote_address // '';
	my $now      = time;
	my $failures = $LOGIN_FAILURES{ Scalar::Util::refaddr($self->app) } //= {};
	for my $addr (keys %{$failures}) {
		$failures->{$addr} = [ grep { $_ > $now - $LOGIN_WINDOW } @{ $failures->{$addr} } ];
		delete $failures->{$addr} unless @{ $failures->{$addr} };
	}
	my $seen = $failures->{$who} // [];
	if (@{$seen} >= $LOGIN_ATTEMPTS) {
		my $minutes = int(($seen->[0] + $LOGIN_WINDOW - $now + 59) / 60) || 1;
		return _render_login($self, error => sprintf(Database::BI::Controller::Dashboard::_message_text('error_login_locked'), $minutes), status => 429);
	}

	unless (Database::BI::Password::verify_password(scalar($self->param('password')) // '', $hash)) {
		push @{ $failures->{$who} //= [] }, $now;
		$self->app->log->warn("Wrong password from $who");
		return _render_login($self, error => Database::BI::Controller::Dashboard::_message_text('error_login_failed'), status => 401);
	}

	delete $failures->{$who};
	$self->session(login => _login_mark($self, $hash));
	return $self->redirect_to(_login_return(scalar $self->param('return')));
}

sub logout ($self) {
	$self->session(expires => 1);
	return $self->redirect_to(defined _login_hash($self) ? '/login' : '/');
}

=head1 ACTIONS

=head2 export_data

C<GET /export> -- Stream the current logical view as a browser file download.

=head3 API SPECIFICATION

=head4 INPUT

  ?l=        string   (required) Left table spec.
  ?j=        string   (repeatable) Join steps.
  ?f=        string   (repeatable) Filter specs.
  ?format=   string   "csv" (default), "sqlite", "json" or "pdf".
  ?xcol=     string   (repeatable) Keep only these columns, in this order.

=head4 DOMAIN CONSTRAINTS: ?xcol=

Each C<xcol> is the exact name of one column of the view.  The file holds
those columns, in the order the C<xcol> values are given.

=over 4

=item Valid partitions

No C<xcol> at all: every column is exported, as before.  One or more names the
view has: only those columns.  The same name twice: the first one counts.

=item Ignored, not an error

A name the view does not have, or an empty value.  If no name is left after
this, every column is exported.  A column that a filter or a calculated field
uses can still be left out of the file: the rows are worked out first, and the
columns are chosen last.

=back

The Export panel sends one C<xcol> for each column its table still shows, in
the table's order.  Deleting a column, or dragging it to a new place, changes
only the page in the browser, so this is how the server learns about it.

=head4 DOMAIN CONSTRAINTS: ?format=

Exact lowercase string match.

=over 4

=item Valid partitions

C<csv> (explicit CSV), C<sqlite> (SQLite binary), C<json> (JSON array),
C<pdf> (a table under a heading naming the filters and time range; also
takes C<sort=> and C<dir=>; 413 past config C<print_pdf_max_rows>, default
200,000), absent/undef (defaults to CSV).

=item Invalid partitions (all fall back to CSV)

Any value not in the valid set (e.g. C<SQLITE>, C<Json>).

=back

=head4 OUTPUT

  200 text/csv                  Content-Disposition: attachment; filename=<name>.csv
  200 application/vnd.sqlite3   Content-Disposition: attachment; filename=<name>.db
  200 application/json          Content-Disposition: attachment; filename=<name>.json
  404 application/json          { "error": "Table not found" }
  500 text/plain                The SQLite file could not be built (no driver, no
                                temporary space); the reason goes to the log.

=head3 MESSAGES

  error_export_sqlite -- the SQLite file could not be built.

=head3 COMMON PITFALLS

=over 4

=item *

A link without C<xcol> exports every column, even if the page it came from had
columns deleted.  Only the Export panel adds C<xcol>.

=item *

C<xcol> names are matched exactly, including upper and lower case.  C<Name> and
C<name> are different columns.

=item *

If every C<xcol> is wrong (a typo, or a column that is not in this view), you
get all the columns, not an empty file.

=item *

In the JSON file each row is an object whose keys follow the column order.  A
row that has no value for a column gets C<null> for it, so every row has the
same keys.

=back

=head3 ENCODING

Column names and cell values may hold any UTF-8 text: accents, Chinese,
Arabic, emoji.  C<xcol> values must be sent as UTF-8 and percent-encoded in a
URL (C<caf%C3%A9> for a C<cafe> with an accent on the last letter).  CSV and JSON are written as UTF-8.

=head3 FORMAL SPECIFICATION

  export_data == lambda self .
    let (recs, cols, label) = _run_export_pipeline() in
    pre  recs /= undef
    let want = [c in params('xcol') | c /= '' /\ c in cols] in
    let keep = if want = [] then cols else dedupe(want) in
    post if format = 'sqlite' then render_sqlite(project(recs, keep), keep)
         else if format = 'json' then render_json(project(recs, keep), keep)
         else render_csv(project(recs, keep), keep)

=head3 EXAMPLE

  GET /export?l=table:sales&format=csv     -> downloads sales.csv
  GET /export?l=table:sales&format=sqlite  -> downloads sales.db
  GET /export?l=table:sales&format=json    -> downloads sales.json

  # Only two columns, name first:
  GET /export?l=table:sales&format=csv&xcol=name&xcol=id

=cut

sub export_data ($self) {
	my ($records, $columns, $left_label) = $self->_run_export_pipeline;
	return if $self->stash('_reduce_error');
	return $self->reply->not_found unless $records;

	# Surface schema-type-mismatch warnings in a response header so API
	# consumers (and the user via browser dev tools) can see them even
	# though exports render no HTML template.
	my $warnings = $self->stash('schema_warnings') // [];
	if (@$warnings) {
		my $hdr = join('; ', map { s/\s+/ /gr =~ s/^\s+|\s+$//gr } @$warnings);
		$self->res->headers->header('X-BI-Warnings' => $hdr);
	}

	($records, $columns) = Database::BI::Controller::Dashboard::_export_selection($self, $records, $columns);

	my $format = $self->param('format') // 'csv';
	(my $safe_name = lc $left_label) =~ s/[^a-z0-9_]+/_/g;

	return $self->_render_pdf($records, $columns, $safe_name, $left_label) if $format eq 'pdf';

	return $format eq 'sqlite' ? $self->_render_sqlite($records, $columns, $safe_name)
	     : $format eq 'json'   ? $self->_render_json($records, $columns, $safe_name)
	     :                       $self->_render_csv($records, $columns, $safe_name);
}

=head2 export_write

C<POST /export> -- Write the current logical view to a chosen filesystem path.

=head3 API SPECIFICATION

=head4 INPUT

  l=         string   (required) Left table spec.
  j=         string   (repeatable) Join steps.
  f=         string   (repeatable) Filter specs.
  xcol=      string   (repeatable) Keep only these columns, in this order (the
                      columns the table still shows).  Unknown names are ignored;
                      none left means every column.
  dir=       string   Target directory (must exist; resolved via realpath).  Inside
                      config file_roots and export_dirs when they are set.
  filename=  string   Output filename including extension.  Extension determines
                      format: C<.csv> -> RFC 4180 CSV; C<.sql> -> SQLite;
                      C<.json> -> JSON array of row objects.

=head4 DOMAIN CONSTRAINTS: xcol=

Same rule as for C<GET /export>.  Each C<xcol> names one column of the view.
The file holds those columns, in the order given.  Names the view lacks are
ignored, and if none are left every column is written.  The Export panel sends
the columns its table still shows, so a column you deleted in the page is not
saved, and a column you dragged to a new place is saved in the new place.  A
JSON file has its keys in that order too.

=head4 DOMAIN CONSTRAINTS: filename=

The extension check uses C</\.csv\z/i> (CSV), C</\.sql\z/i> (SQLite), or
C</\.json\z/i> (JSON): the C</i> flag makes matching case-insensitive, so
C<.CSV>, C<.SQL>, and C<.JSON> are accepted alongside lowercase forms.
Everything else returns 415.

Path separator characters (C</> and C<\>) in C<filename> are stripped
first via C<m{([^/\\]+)\z}> -- only the basename is kept, preventing
directory traversal.

=over 4

=item Valid partitions

C<report.csv>, C<report.sql>, C<report.json>, C<REPORT.CSV>, C<report.SQL>.
A single-character stem (C<a.csv>) is also valid.

=item Invalid partitions (415)

C<report.txt>, C<report> (no extension), empty string.

=back

=head4 OUTPUT

  200 application/json   { "saved": "/abs/path/to/file" }
  403 application/json   { "error": "..." }  -- a hidden target; dir outside
                                                  file_roots or export_dirs; a name
                                                  that is a link, folder or anything
                                                  but a plain file; or a request
                                                  another site's page made
  401 application/json   { "error": "..." }  -- password_hash set, not logged in
  404 application/json   { "error": "..." }  -- bad dir or table not found
  415 application/json   { "error": "..." }  -- unsupported extension
  500 application/json   { "error": "..." }  -- write failure

=head3 MESSAGES

  error_dir_not_found   -- realpath of dir failed or result is not a directory.
  error_ext_required    -- filename extension is not .csv, .sql or .json.
  error_hidden_target   -- the directory, after realpath, or the filename has a
                           part starting with a dot (~/.config, .vscode/,
                           .profile.json): those hold settings, and
                           GET /api/dirs never offers them.
  error_outside_roots   -- dir is outside config file_roots.
  error_outside_export_dirs
                        -- dir is outside config export_dirs.
  error_export_not_file -- the name is already a link, a folder or another
                           non-file: a link could lead the export anywhere.
  error_cross_site, error_host_refused
                        -- from request_refusal, before this action runs.
  error_write_failed    -- DBI or filesystem write threw.

A refusal names the folder as C<dir> spelled it, though the checks are made
on its realpath.  The C<saved> path of a success is the realpath: where the
file is.

The file is written to a temporary file (C<.bi-export-XXXXXXXX>) in C<dir> and
renamed over the name, so a reader never sees half a file and a link made
after the check is replaced, not followed.  It gets the replaced file's mode,
or C<0666 & ~umask> for a new one; on failure the temporary file is removed.

=head3 COMMON PITFALLS

=over 4

=item *

C<xcol> is a list, so send it once for each column (C<xcol=name&xcol=id>), not
as one comma-separated value.

=item *

A script that calls C<POST /export> without C<xcol> gets every column.

=item *

The file name decides the format.  C<report.json> is JSON even if you meant
CSV.

=item *

A column that is not in the view is skipped quietly.  Check the file if the
columns look wrong.

=back

=head3 ENCODING

C<filename> and the column names may hold any UTF-8 text.  The body must be
sent as UTF-8 (C<application/x-www-form-urlencoded>).  The file itself is
written as UTF-8, with no byte order mark.

=head3 FORMAL SPECIFICATION

  export_write == lambda self .
    let dir  = realpath(param('dir'))      in
    let file = dir / strip_path(param('filename')) in
    pre  is_dir(dir) /\ ext(file) in {csv, sql, json}
    let (recs, cols, _) = _run_export_pipeline() in
    pre  recs /= undef
    let want = [c in params('xcol') | c /= '' /\ c in cols] in
    let keep = if want = [] then cols else dedupe(want) in
    post spurt(file, serialise(project(recs, keep), keep))
         /\ render_json({ saved: file.to_string })

=head3 EXAMPLE

  POST /export  l=table:sales dir=/home/user/exports filename=report.csv
    -> { "saved": "/home/user/exports/report.csv" }

  # Only two columns, in this order:
  POST /export  l=table:sales dir=/home/user/exports filename=short.json
                xcol=name xcol=id
    -> { "saved": "/home/user/exports/short.json" }

=cut

sub export_write ($self) {
	my $dir      = $self->param('dir')      // '';
	my $filename = $self->param('filename') // '';

	if (my $refusal = Database::BI::Controller::Dashboard::_outside_roots($self, $dir) // Database::BI::Controller::Dashboard::_outside_export_dirs($self, $dir)) {
		return $self->render(json => { error => $refusal }, status => 403);
	}
	my $dest_dir = eval { Mojo::File->new($dir)->realpath };
	unless (defined $dest_dir && -d $dest_dir) {
		return $self->render(
			json   => { error => $self->_i18n('error_dir_not_found', $dir) },
			status => 404,
		);
	}

	# A NUL is not part of any file name, only a way of hiding the real extension.
	$filename = '' if $filename =~ /\0/;

	# Strip any path separators the browser might include.
	($filename) = $filename =~ m{([^/\\]+)\z};

	# A dot-folder or dot-file holds some program's settings (~/.config, a
	# .vscode/settings.json), which a .json export could replace.  The folder
	# list the panel offers (GET /api/dirs) leaves them out too.
	# The checks read the resolved folder; a refusal names the one the reader
	# asked for, as every other message does (macOS's tempdir is under /var,
	# a link to /private/var, so the two differ there).
	my $asked = Mojo::File->new($dir);
	my @names = (File::Spec->splitdir($dest_dir->to_string), $filename // '');
	if (grep { /\A\./ && $_ ne '.' && $_ ne '..' } @names) {
		return $self->render(
			json   => { error => $self->_i18n('error_hidden_target', $asked->child($filename // '')->to_string) },
			status => 403,
		);
	}
	my $format;
	if    ($filename && $filename =~ /\.csv\z/i)  { $format = 'csv';    }
	elsif ($filename && $filename =~ /\.sql\z/i)  { $format = 'sqlite'; }
	elsif ($filename && $filename =~ /\.json\z/i) { $format = 'json';   }
	else {
		return $self->render(
			json   => { error => $self->_i18n('error_ext_required') },
			status => 415,
		);
	}

	my ($records, $columns, $left_label) = $self->_run_export_pipeline;
	return if $self->stash('_reduce_error');
	return $self->render(json => { error => 'Table not found' }, status => 404)
		unless $records;

	($records, $columns) = Database::BI::Controller::Dashboard::_export_selection($self, $records, $columns);

	my $dest = $dest_dir->child($filename);
	# A link (or a folder, a pipe) already at the name is not replaced: written
	# through, a link inside the folders would put the export wherever it
	# points, outside file_roots or export_dirs, or into a dot-file.
	if (-l $dest || (-e $dest && !-f $dest)) {
		return $self->render(json => { error => sprintf(Database::BI::Controller::Dashboard::_message_text('error_export_not_file'), $asked->child($filename)->to_string) }, status => 403);
	}
	my $tmp;
	my $ok = eval {
		my $bytes = $format eq 'csv' ? Database::BI::Controller::Dashboard::_serialize_csv($records, $columns)
		          : $format eq 'json' ? Database::BI::Controller::Dashboard::_serialize_json($records, $columns)
		          : $self->_write_sqlite_db($records, $columns);
		# Written beside it and renamed over it: a rename replaces whatever
		# is at the name, a link made since the check included, and never
		# follows it, and a reader never sees half a file.
		(my $fh, $tmp) = tempfile('.bi-export-XXXXXXXX', DIR => $dest_dir->to_string, UNLINK => 0);
		binmode $fh;
		print {$fh} $bytes or croak "$tmp: $!";
		close $fh or croak "$tmp: $!";
		# tempfile makes it 0600: give it the mode of the file it replaces, as
		# writing over that one did, or the mode a new file gets.
		my @old = stat $dest->to_string;
		chmod(@old ? $old[2] & oct('7777') : 0666 & ~umask(), $tmp);
		rename $tmp, $dest->to_string or croak "$dest: $!";
		undef $tmp;
		1;
	};
	my $err = $@;
	unlink $tmp if defined $tmp;
	return $self->render(
		json   => { error => $self->_i18n('error_write_failed', Database::BI::Controller::Dashboard::_tidy_error($err)) },
		status => 500,
	) unless $ok;

	$self->render(json => { saved => $dest->to_string });
}

=head2 dirs_api

C<GET /api/dirs> -- Return a JSON directory listing for the export panel.

=head3 API SPECIFICATION

=head4 INPUT

  ?path=   string   Directory to list.  Default: the first config export_dirs
                    entry, else $HOME if it is inside file_roots, else the first
                    root.  Returns 404 when not a directory.  Hidden entries
                    (names starting with ".") are excluded.

=head4 OUTPUT

  200 application/json
    {
      "path":   "/abs/path",
      "parent": "/abs/parent" or null (at the filesystem root, or when the
                 parent is outside file_roots or export_dirs),
      "dirs":   [ { "name": "alpha", "path": "/abs/path/alpha" }, ... ]
    }

  403 application/json   { "error": "..." }  -- path outside file_roots or
                                                  export_dirs, whether or not it
                                                  exists
  404 application/json   { "error": "Not a directory" }

=head3 MESSAGES

  error_outside_roots, error_outside_export_dirs -- the 403 above.

=head3 FORMAL SPECIFICATION

  dirs_api == lambda self .
    let dir = realpath(param('path') // first(export_dirs) // first_root) in
    pre  inside(dir, file_roots) /\ inside(dir, export_dirs) /\ is_dir(dir)
    post render_json({ path: dir, parent: parent(dir), dirs: subdirs(dir) })

=head3 EXAMPLE

  GET /api/dirs?path=/home/user  -> {"path":"/home/user","parent":"/home","dirs":[...]}

=cut

sub dirs_api ($self) {
	my $raw = $self->param('path') // (Database::BI::Controller::Dashboard::_export_dirs($self))[0] // Database::BI::Controller::Dashboard::_first_root($self);
	if (my $refusal = Database::BI::Controller::Dashboard::_outside_roots($self, $raw) // Database::BI::Controller::Dashboard::_outside_export_dirs($self, $raw)) {
		return $self->render(json => { error => $refusal }, status => 403);
	}
	my $dir = eval { Mojo::File->new($raw)->realpath };
	return $self->render(json => { error => 'Not a directory' }, status => 404)
		unless defined $dir && -d $dir;

	my $listing = $self->_list_dir($dir, 0);
	my $parent  = $dir->dirname;
	my $up      = $parent->to_string ne $dir->to_string && !Database::BI::Controller::Dashboard::_outside_roots($self, $parent->to_string)
		&& !Database::BI::Controller::Dashboard::_outside_export_dirs($self, $parent->to_string);

	$self->render(json => {
		path   => $dir->to_string,
		parent => ($up ? $parent->to_string : undef),
		dirs   => $listing->{dirs},
	});
}

=head2 stat_api

C<GET /api/stat> -- Return filesystem metadata for a file path.

Used by the home page tooltip to show modification time and size for recently
opened files without a page reload.

=head3 API SPECIFICATION

=head4 INPUT

  ?path=   string   Absolute path to query.  Returns HTTP 400 when absent.

=head4 OUTPUT

  200 application/json   (file exists)
    { "exists": true, "path": "/resolved/path", "mtime": 1700000000, "size": 4096 }

  200 application/json   (file does not exist)
    { "exists": false, "path": "/original/path" }

  400 application/json   { "error": "\"path\" parameter is required" }

C<mtime> is Unix epoch seconds.  C<size> is bytes.  A missing/unresolvable
path returns HTTP 200 with C<exists: false> (not 404) so the UI can
distinguish "file was deleted" from a request error.

=head3 MESSAGES

  error_path_required   -- the "path" query parameter was not supplied.

=head3 FORMAL SPECIFICATION

  stat_api == lambda self .
    let path = param('path') in
    pre  path /= undef
    let file = realpath(path) in
    post if is_file(file) then
           render_json({ exists: true, mtime: mtime(file), size: size(file) })
         else render_json({ exists: false })

=head3 EXAMPLE

  GET /api/stat?path=/data/sales.csv
    -> { "exists": true, "path": "/data/sales.csv", "mtime": 1700000000, "size": 1234 }

  GET /api/stat?path=/deleted.csv
    -> { "exists": false, "path": "/deleted.csv" }

=cut

sub stat_api ($self) {
	my $path = $self->param('path');
	unless (defined $path && length $path) {
		return $self->render(
			json   => { error => $self->_i18n('error_path_required') },
			status => 400,
		);
	}

	my $file = eval { Mojo::File->new($path)->realpath };
	# Restrict to files with a supported data extension so stat_api cannot be
	# used as a filesystem oracle to probe /etc/shadow, /root/.ssh/, etc.; and,
	# with file_roots, to files inside them, said the same way.
	return $self->render(json => { exists => \0, path => $path })
		unless defined $file && -f $file && $file->basename =~ $EXT_RE && !Database::BI::Controller::Dashboard::_outside_roots($self, $path);

	my @s = stat $file->to_string;

	# For SQLite files, count user tables so the home-page tooltip can show
	# "SQLite database - N tables". Silently omit the count if the file is
	# not actually a SQLite file (e.g. a Berkeley DB .db file).
	my $table_count;
	if ($file->basename =~ /\.(?:sql|sqlite|sqlite3|db)\z/i) {
		eval {
			require Database::Join::Catalog;
			$table_count = scalar @{ Database::Join::Catalog->tables(file => $file->to_string) };
		};
	}

	$self->render(json => {
		exists => \1,
		path   => $file->to_string,
		mtime  => $s[9],
		size   => $s[7],
		(defined $table_count ? (table_count => $table_count) : ()),
	});
}

=head2 upload_file

C<POST /upload> -- Accept a drag-and-dropped data file and return a redirect URL.

The file is saved under its original filename in a managed subdirectory of
C<< <uploads_dir>/ >>.  The subdirectory name is randomised so that
concurrent uploads of files with the same name do not collide.

=head3 API SPECIFICATION

=head4 INPUT

Multipart form upload, field name: C<file>.

  file   upload   Supported extensions: csv, db, sql, xml, tsv, psv.

=head4 OUTPUT

  200 application/json   { "url": "/open?path=/abs/path/file.csv", "path": "/abs/path/file.csv",
                           "encoding": "UTF-8" }
  400 application/json   { "error": "No file received" }
  413 application/json   { "error": "File too large to upload (limit: 50 MB)" }
  415 application/json   { "error": "Unsupported file type. Accepted: ..." }
  500 application/json   { "error": "Could not save uploaded file" }

=head3 MESSAGES

  error_upload_none       -- no file was received in the multipart upload.
  error_upload_ext        -- the file's extension is not in the supported list.
  error_upload_too_large  -- the upload body exceeded MAX_UPLOAD_MIB (50 MiB).
  error_upload_save       -- move_to failed or the destination file was not
                             created (I/O error, full disk, permission error).
  upload_encoding_note    -- a CSV, TSV, PSV, JSON or JSON Lines upload was not
                             UTF-8; it was converted, and the reply's C<note>
                             and the table page say what it was read as.

=head3 IMPLEMENTATION NOTES

A text upload that is not valid UTF-8 is read as Windows-1252 and saved as
UTF-8; one with a UTF-16 byte-order mark is read as UTF-16 (C<_convert_upload>).
The reply then carries C<encoding> and C<note>, and C<url> ends C<&enc=NAME>,
which makes the table page show the note.  Other files are not touched.

The C<move_to> call is wrapped with the C<eval { ...; 1 }> idiom (not
C<eval {}> + C<if ($@)>).  Mojolicious dispatch and DESTROY-phase evals can
leave C<$@> set before the action runs; checking C<if ($@)> after a new eval
may fire falsely on that stale value.  C<eval { move_to(); 1 }> returns 1 on
success and C<undef> on exception, so the result is independent of any prior
C<$@> value.

=head3 FORMAL SPECIFICATION

  upload_file == lambda self .
    let upload = req.upload('file') in
    pre  upload /= undef /\ basename(upload.filename) =~ EXT_RE
         /\ NOT req->is_limit_exceeded
         /\ upload.size <= MAX_UPLOAD_BYTES
    let dest = uploads_dir/<random>/<filename> in
    let ok = eval { upload.move_to(dest); 1 } in
    pre  ok /\ -f dest
    post render_json({ url: '/open?path=' ++ url_escape(dest), path: dest })

=head3 EXAMPLE

  POST /upload  (multipart: file=@sales.csv)
    -> { "url": "/open?path=%2F...%2Fsales.csv", "path": "/.../.uploads/abc123/sales.csv" }

=cut

sub upload_file ($self) {
	my $upload = $self->req->upload('file');
	unless ($upload && $upload->filename) {
		return $self->render(
			json   => { error => $self->_i18n('error_upload_none') },
			status => 400,
		);
	}

	# Enforce upload size limit.  max_request_size in startup() sets the
	# transport-layer cap, but Mojolicious still calls the controller when the
	# limit fires (with req->is_limit_exceeded true and partial content in the
	# upload asset).  Check is_limit_exceeded first; fall through to an asset
	# size check as a belt-and-braces guard for any bytes that slipped through.
	if ($self->req->is_limit_exceeded || $upload->size > $MAX_UPLOAD_BYTES) {
		return $self->render(
			json   => { error => $self->_i18n('error_upload_too_large', $MAX_UPLOAD_MIB) },
			status => 413,
		);
	}

	# /s so .* matches \n; a percent-decoded newline inside a browser filename
	# must not silently truncate the directory-strip, leaving "dir\ncomponent" in.
	(my $filename = $upload->filename) =~ s{.*[/\\]}{}s;
	unless ($filename && $filename =~ $EXT_RE) {
		return $self->render(
			json   => { error => $self->_i18n('error_upload_ext') },
			status => 415,
		);
	}

	# Store uploads in <uploads_dir>/<random_subdir>/<original_filename>.  The
	# staging directory comes from the app (config uploads_dir, default
	# <app_home>/.uploads) so a deployment can point it at a writable disc and
	# a test can keep its uploads out of the directory another process clears.
	# Using the original filename is essential: Database::Abstraction derives
	# the table name from the file stem, so "sales.csv" must stay "sales.csv".
	# The random subdirectory prevents collisions from concurrent same-name uploads.
	my $uploads_base = $self->app->_uploads_dir;
	my $sub_dir = eval {
		$uploads_base->make_path unless -d $uploads_base;
		tempdir(DIR => $uploads_base->to_string, CLEANUP => 0);
	};
	unless (defined $sub_dir) {
		$self->app->log->error("Cannot stage an upload in $uploads_base: " . Database::BI::Controller::Dashboard::_tidy_error($@));
		return $self->render(
			json   => { error => $self->_i18n('error_upload_save') },
			status => 500,
		);
	}
	my $dest    = Mojo::File->new($sub_dir)->child($filename)->to_string;

	# move_to returns the destination Mojo::File on success; croaks on I/O
	# failure.  Wrap in eval so a disk error becomes a 500 JSON response
	# rather than a bare Mojolicious exception page.
	# Use the "eval { ...; 1 }" idiom: $ok is undef only when THIS eval
	# threw, avoiding false positives from a stale $@ left by Mojo's
	# internal dispatch code that runs before the controller action.
	my $ok = eval { $upload->move_to($dest); 1 };
	if (!$ok || !-f $dest) {
		remove_tree($sub_dir);
		return $self->render(
			json   => { error => $self->_i18n('error_upload_save') },
			status => 500,
		);
	}

	# A file that is not UTF-8 is converted, and the reply says what it was read as.
	my ($encoding, $converted) = $filename =~ $TEXT_EXT_RE ? _convert_upload($dest) : ('UTF-8', 0);
	$encoding //= 'UTF-8';

	$self->render(json => {
		url  => '/open?path=' . url_escape($dest) . ($converted ? '&enc=' . url_escape($encoding) : ''),
		path => $dest,
		encoding => $encoding,
		($converted ? (note => $self->_i18n('upload_encoding_note', $encoding)) : ()),
	});
}

# _convert_upload($path) -> ($encoding, $converted)
#
# Purpose: Names the encoding of an uploaded text file and, when it is not
#          UTF-8, rewrites it as UTF-8, which is what every reader here expects.
# Entry:   $path is the staged copy (nobody else reads it yet).
# Exit:    ('UTF-8', 0) for ASCII and UTF-8, with or without a BOM (a BOM is
#          read past elsewhere); ('UTF-16LE' | 'UTF-16BE', 1) for a file with
#          that BOM; ('Windows-1252', 1) for any other bytes, the encoding of
#          Excel's plain "CSV" on Windows (Latin-1 text reads the same except
#          for 0x80-0x9F).  An unreadable or unwritable file is left alone.
sub _convert_upload ($path) {
	local ($@, $!);
	my $bytes = eval { Mojo::File->new($path)->slurp };
	return ('UTF-8', 0) unless defined $bytes && length $bytes;
	my ($name, $text);
	if ($bytes =~ /\A\xFF\xFE(?!\x00\x00)/) {
		($name, $text) = ('UTF-16LE', Encode::decode('UTF-16LE', substr($bytes, 2)));
	} elsif ($bytes =~ /\A\xFE\xFF/) {
		($name, $text) = ('UTF-16BE', Encode::decode('UTF-16BE', substr($bytes, 2)));
	} elsif (eval { Encode::decode('UTF-8', $bytes, Encode::FB_CROAK() | Encode::LEAVE_SRC()); 1 }) {
		return ('UTF-8', 0);
	} else {
		($name, $text) = ('Windows-1252', Encode::decode('cp1252', $bytes));
	}
	my $ok = eval { Mojo::File->new($path)->spurt(Encode::encode('UTF-8', $text)); 1 };
	return $ok ? ($name, 1) : ('UTF-8', 0);
}

sub clear_uploads ($self) {
	my $uploads_dir = $self->app->_uploads_dir;

	return $self->render(json => { freed => 0, count => 0 })
		unless -d $uploads_dir;

	my ($freed, $count) = (0, 0);

	# Each upload lands in <uploads_dir>/<random_subdir>/<filename>.
	# Iterate the subdirs, tally file sizes, then remove each subdir tree.
	my $ok = eval {
		$uploads_dir->list({ dir => 1 })->each(sub {
			my ($entry) = @_;
			if (-d $entry) {
				$entry->list->each(sub {
					my ($file) = @_;
					return unless -f $file;
					$freed += (-s $file) // 0;
					$count++;
				});
				$entry->remove_tree;
			} elsif (-f $entry) {
				$freed += (-s $entry) // 0;
				$count++;
				unlink $entry->to_string;
			}
		});
		1;
	};
	unless ($ok) {
		$self->app->log->error("Cannot clear $uploads_dir: " . Database::BI::Controller::Dashboard::_tidy_error($@));
		return $self->render(json => { error => $self->_i18n('error_uploads_clear') }, status => 500);
	}

	$self->render(json => { freed => $freed, count => $count });
}


1;

__END__

=encoding utf8

=head1 NAME

Database::BI::Controller::ExportAccess - export and access

=head1 VERSION

0.028.0

=head1 DESCRIPTION

Export (download, print and save on the server), uploads, the file chooser, the login and the checks on who may make a request.

This class inherits L<Database::BI::Controller::Dashboard>, which holds the data pipeline and the
helpers every page shares.  The routes that reach its actions are in
L<Database::BI>.  What each action takes and returns is documented in
L<Database::BI::Controller::Dashboard>.

=head1 AUTHOR

Nigel Horne C<< <njh@nigelhorne.com> >>

=head1 LICENCE AND COPYRIGHT

Copyright 2026 Nigel Horne.

Usage is subject to the GPL2 licence terms.
If you use it,
please let me know.

=cut
