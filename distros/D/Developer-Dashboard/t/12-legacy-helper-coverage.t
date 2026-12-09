use strict;
use warnings;

use Capture::Tiny qw(capture);
use Cwd qw(cwd);
use Errno qw(EINTR EIO);
use File::Basename qw(dirname);
use File::Path qw(make_path);
use File::Spec;
use File::Temp qw(tempdir tempfile);
use POSIX qw(:sys_wait_h);
use Test::More;
use Time::HiRes qw(time);
use URI::Escape qw(uri_escape uri_unescape);

use lib 'lib';

use Developer::Dashboard::DataHelper qw(j je);
use Developer::Dashboard::Auth;
use Developer::Dashboard::FileRegistry;
use Developer::Dashboard::JSON qw(json_encode);
use Developer::Dashboard::PageDocument;
use Developer::Dashboard::PageRuntime;
use Developer::Dashboard::GoRoutine ();
use Developer::Dashboard::PageRuntime::StreamHandle;
use Developer::Dashboard::PageStore;
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::SessionStore;
use Developer::Dashboard::Web::App;
my $home = tempdir(CLEANUP => 1);
local $ENV{HOME} = $home;
local $ENV{DEVELOPER_DASHBOARD_BOOKMARKS};
local $ENV{DEVELOPER_DASHBOARD_CONFIGS};
local $ENV{DEVELOPER_DASHBOARD_CHECKERS};
chdir $home or die "Unable to chdir to $home: $!";
my $auto_projects = File::Spec->catdir( $home, 'projects' );
make_path($auto_projects);

use Developer::Dashboard::Folder;
use Developer::Dashboard::Zipper qw(zip unzip _cmdx _cmdp __cmdx acmdx Ajax);

sub form_body {
    my (@pairs) = @_;
    my @encoded;
    while (@pairs) {
        my ( $name, $value ) = splice @pairs, 0, 2;
        push @encoded, uri_escape($name) . '=' . uri_escape( defined $value ? $value : '' );
    }
    return join '&', @encoded;
}

is( Developer::Dashboard::Folder->dd, File::Spec->catdir( $home, '.developer-dashboard' ), 'Folder dd lazily bootstraps the runtime root before configure' );
is( Developer::Dashboard::Folder->runtime_root, File::Spec->catdir( $home, '.developer-dashboard' ), 'Folder runtime_root lazily bootstraps through AUTOLOAD before configure' );
{
    my $runtime_home = File::Spec->catdir( $home, '.developer-dashboard' );
    make_path( File::Spec->catdir( $runtime_home, '.git' ) );
    chdir $runtime_home or die "Unable to chdir to $runtime_home: $!";
    is( Developer::Dashboard::Folder->dd, $runtime_home, 'Folder dd does not append a nested runtime root when cwd is the home runtime repository' );
    is( Developer::Dashboard::Folder->runtime_root, $runtime_home, 'Folder runtime_root stays at the home runtime root when cwd is the home runtime repository' );
    chdir $home or die "Unable to chdir to $home: $!";
}

my $workspace = File::Spec->catdir( $home, 'workspace' );
my $project   = File::Spec->catdir( $workspace, 'demo' );
mkdir $workspace;
mkdir $project;

my $paths = Developer::Dashboard::PathRegistry->new(
    home            => $home,
    workspace_roots => [$workspace],
    project_roots   => [$workspace],
);
my $files = Developer::Dashboard::FileRegistry->new( paths => $paths );
my $pages = Developer::Dashboard::PageStore->new( paths => $paths );

Developer::Dashboard::Folder->configure(
    paths   => $paths,
    aliases => { alias_demo => $project },
);

is( Developer::Dashboard::Folder->home, $home, 'Folder home resolves current home' );
ok( Developer::Dashboard::Folder->tmp, 'Folder tmp resolves a temp dir' );
is( Developer::Dashboard::Folder->dd, $paths->runtime_root, 'Folder dd resolves runtime root' );
is( Developer::Dashboard::Folder->runtime_root, $paths->runtime_root, 'Folder AUTOLOAD resolves runtime_root through the legacy runtime alias' );
is( Developer::Dashboard::Folder->bookmarks, $paths->dashboards_root, 'Folder bookmarks resolves dashboards root' );
is( Developer::Dashboard::Folder->bookmarks_root, $paths->dashboards_root, 'Folder AUTOLOAD resolves bookmarks_root through the legacy bookmarks alias' );
is( Developer::Dashboard::Folder->configs, $paths->config_root, 'Folder configs resolves config root' );
is( Developer::Dashboard::Folder->config_root, $paths->config_root, 'Folder AUTOLOAD resolves config_root through the legacy configs alias' );
is_deeply( Developer::Dashboard::Folder->all, $paths->all_paths, 'Folder all returns the full d2 paths inventory' );
ok( -d Developer::Dashboard::Folder->postman, 'Folder postman creates the neutral postman directory' );

my $cd_result = Developer::Dashboard::Folder->cd(
    alias_demo => sub {
        my ($ctx) = @_;
        $ctx->{stay}->($ctx->{caller});
        return $ctx->{dir};
    }
);
is( $cd_result, $project, 'Folder cd yields the target directory to the callback' );
my @folder_listing = Developer::Dashboard::Folder->ls('alias_demo');
ok( @folder_listing >= 0, 'Folder ls returns entries for a real directory' );
{
    my $blocked = File::Spec->catdir( $home, 'permission-blocked-folder' );
    mkdir $blocked or die "Unable to create $blocked: $!";
    chmod 0000, $blocked or die "Unable to restrict $blocked: $!";
    if ( opendir my $probe, $blocked ) {
        closedir $probe or die "Unable to close permission probe for $blocked: $!";
        chmod 0700, $blocked or die "Unable to restore $blocked: $!";
        pass('Folder permission failure paths are not asserted when this runtime can still read a mode-0000 directory');
        pass('Folder permission failure paths are not asserted when this runtime can still read a mode-0000 directory');
    }
    else {
        ok( !defined Developer::Dashboard::Folder->cd( $blocked, sub { return 1 } ), 'Folder cd returns undef when chdir is denied' );
        is_deeply( [ Developer::Dashboard::Folder->ls($blocked) ], [], 'Folder ls returns an empty list when opendir is denied' );
    }
    chmod 0700, $blocked or die "Unable to restore $blocked: $!";
}
ok( grep( { $_ eq $project } Developer::Dashboard::Folder->locate('demo') ), 'Folder locate finds matching workspace directories' );
is( Developer::Dashboard::Folder->alias_demo, $project, 'Folder AUTOLOAD resolves configured aliases' );
{
    my $repo = File::Spec->catdir( $workspace, 'folder-config-repo' );
    make_path( File::Spec->catdir( $repo, '.git' ) );
    make_path( File::Spec->catdir( $repo, '.developer-dashboard', 'config' ) );
    open my $fh, '>', File::Spec->catfile( $repo, '.developer-dashboard', 'config', 'config.json' ) or die $!;
    print {$fh} <<'JSON';
{
  "path_aliases": {
    "docker": "~/docker-alias"
  }
}
JSON
    close $fh;
    my $docker_alias = File::Spec->catdir( $home, 'docker-alias' );
    make_path($docker_alias);
    local $Developer::Dashboard::Folder::PATHS = undef;
    local %Developer::Dashboard::Folder::ALIASES = ();
    local %Developer::Dashboard::Folder::CONFIG_ALIASES = ();
    local $Developer::Dashboard::Folder::CONFIG_ALIASES_KEY = '';
    my $cwd = Cwd::cwd();
    chdir $repo or die "Unable to chdir to $repo: $!";
    is( Developer::Dashboard::Folder->docker, $docker_alias, 'Folder AUTOLOAD lazily resolves config-backed path aliases in a plain Perl process' );
    chdir $cwd or die "Unable to chdir to $cwd: $!";
}

my $zipped = zip('print qq{ok};');
ok( $zipped->{raw}, 'zip returns a raw token' );
is( unzip( $zipped->{raw} ), 'print qq{ok};', 'unzip reverses raw tokens' );
like( __cmdx( perl => 'print 1;' ), qr/base64 -d \| gunzip/, '__cmdx builds a shell decode pipeline' );
my @cmdx = _cmdx( perl => 'print 1;' );
is_deeply( [ @cmdx[ 0, 1 ] ], [ 'perl', '-e' ], '_cmdx returns shell tuple metadata' );
my @cmdp = _cmdp( perl => 'print 1;' );
is( $cmdp[1], 'perl', '_cmdp returns pipeline metadata' );
my $ajax_url = acmdx( type => 'json', code => 'print qq{{}};' );
like( $ajax_url->{url}{tokenised}, qr{^/ajax\?token=}, 'acmdx builds a tokenised ajax url' );
my $ajax_singleton_url = acmdx( type => 'text', code => 'print qq{ok};', singleton => 'TRANSIENT' );
like( $ajax_singleton_url->{url}{tokenised}, qr/[?&]singleton=TRANSIENT/, 'acmdx carries the optional singleton value into transient ajax urls' );
my ( $ajax_stdout, undef, $ajax_result ) = capture {
    return Ajax( jvar => 'configs.coverage.endpoint', code => 'print qq{{}};' );
};
like( $ajax_stdout, qr/set_chain_value/, 'Ajax prints the legacy config-binding script' );
is( $ajax_result, 'HIDE-THIS', 'Ajax returns the legacy hide marker' );
my ( $templated_ajax_stdout, undef, $templated_ajax_result ) = capture {
    return Ajax(
        jvar => 'configs.coverage.template',
        data => { args => 123 },
        code => 'my $foobar = [% args %];',
    );
};
my ($templated_ajax_token) = $templated_ajax_stdout =~ /[?&]token=([^&']+)/;
ok( defined $templated_ajax_token, 'templated Ajax emits a transient payload token' );
is(
    unzip( uri_unescape($templated_ajax_token) ),
    'my $foobar = 123;',
    'Ajax templates its Perl code using data before encoding the transient URL payload',
);
is( $templated_ajax_result, 'HIDE-THIS', 'templated Ajax code still returns the legacy hide marker' );
my ( $ajax_singleton_stdout, undef, $ajax_singleton_result ) = capture {
    return Ajax( jvar => 'configs.coverage.endpoint', code => 'print qq{{}};', singleton => 'TRANSIENT' );
};
like( $ajax_singleton_stdout, qr/[?&]singleton=TRANSIENT/, 'Ajax carries the optional singleton value into transient ajax bindings' );
is( $ajax_singleton_result, 'HIDE-THIS', 'Ajax still returns the hide marker when a transient singleton is supplied' );
{
    local $Developer::Dashboard::Zipper::AJAX_CONTEXT = {
        source               => 'saved',
        page_id              => 'coverage-page',
        runtime_root         => $paths->runtime_root,
        allow_transient_urls => 0,
    };
    my ( $saved_ajax_stdout, undef, $saved_ajax_result ) = capture {
        return Ajax(
            jvar      => 'configs.coverage.saved',
            file      => 'coverage.json',
            singleton => 'coverage-stream',
            code      => 'print qq{{"ok":1}};',
        );
    };
    like( $saved_ajax_stdout, qr{/ajax/coverage\.json\?type=text&singleton=coverage-stream}, 'Ajax prints a saved bookmark ajax url with the default text type and singleton when a file name is supplied' );
    is( $saved_ajax_result, 'HIDE-THIS', 'saved bookmark Ajax still returns the hide marker' );
    ok( -f Developer::Dashboard::Zipper::saved_ajax_file_path( runtime_root => $paths->runtime_root, file => 'coverage.json' ), 'saved bookmark Ajax stores the named ajax code file under the dashboards ajax tree' );
    SKIP: {
        # On Windows -x is extension-based, so a .json file can never be
        # executable there; the executable bit is a Unix concept.
        skip 'the executable bit has no meaning for a .json file on Windows', 1 if $^O eq 'MSWin32';
        ok( -x Developer::Dashboard::Zipper::saved_ajax_file_path( runtime_root => $paths->runtime_root, file => 'coverage.json' ), 'saved bookmark Ajax marks the stored dashboards ajax tree file executable' );
    }
    is( Developer::Dashboard::Zipper::load_saved_ajax_code( runtime_root => $paths->runtime_root, file => 'coverage.json' ), 'print qq{{"ok":1}};', 'saved bookmark Ajax stored code can be loaded back from the dashboards ajax tree' );
    my $saved_ajax_error = eval {
        Ajax(
            jvar => 'configs.coverage.saved',
            code => 'print qq{{"ok":1}};',
        );
        '';
    } || $@;
    like( $saved_ajax_error, qr/file is required/, 'saved bookmark Ajax requires a file name when transient token urls are disabled' );
}
{
    my $existing_path = Developer::Dashboard::Zipper::saved_ajax_file_path(
        runtime_root => $paths->runtime_root,
        file         => 'existing.sh',
    );
    my $existing_dir = dirname($existing_path);
    make_path($existing_dir);
    open my $fh, '>', $existing_path or die $!;
    print {$fh} "#!/bin/sh\nprintf 'existing coverage\\n'\n";
    close $fh;
    chmod 0700, $existing_path or die $!;

    local $Developer::Dashboard::Zipper::AJAX_CONTEXT = {
        source               => 'saved',
        page_id              => 'coverage-existing',
        runtime_root         => $paths->runtime_root,
        allow_transient_urls => 0,
    };
    my ( $stdout, undef, $result ) = capture {
        return Ajax(
            jvar => 'configs.coverage.existing',
            file => 'existing.sh',
            type => 'text',
        );
    };
    like( $stdout, qr{/ajax/existing\.sh\?type=text}, 'Ajax prints a saved bookmark ajax url when only an existing file name is supplied' );
    is( $result, 'HIDE-THIS', 'saved bookmark Ajax with only a file still returns the hide marker' );
    is( Developer::Dashboard::Zipper::load_saved_ajax_code( runtime_root => $paths->runtime_root, file => 'existing.sh' ), "#!/bin/sh\nprintf 'existing coverage\\n'\n", 'saved bookmark Ajax with only a file leaves the existing executable content unchanged' );
}

is_deeply( je( j( { ok => 1 } ) ), { ok => 1 }, 'DataHelper je decodes JSON created by j' );
is_deeply( Developer::Dashboard::PageDocument::_decode_structured_json('{"ok":1}'), { ok => 1 }, 'PageDocument structured JSON decoder returns parsed hashes' );
is( Developer::Dashboard::PageDocument::_template_value( 'stash.name', { stash => { name => 'Modern' } } ), 'Modern', 'PageDocument template-value helper resolves nested keys' );

my $modern_page = Developer::Dashboard::PageDocument->from_instruction(<<'PAGE');
=== TITLE ===
Modern Title

=== DESCRIPTION ===
Modern Note

=== STASH ===
{"name":"Modern"}

=== HTML ===
<div>[% stash.name %] [% method("Developer::Dashboard::Folder","home") %] [% func("unused") %]</div>

=== CODE1 ===
print "MODERN";
PAGE
is( $modern_page->as_hash->{title}, 'Modern Title', 'PageDocument still parses modern source as input' );
is( $modern_page->render_template('ignored'), $modern_page, 'render_template compatibility method returns the page object' );
like( $modern_page->canonical_json, qr/Modern Title/, 'canonical_json serializes page content' );

my $runtime = Developer::Dashboard::PageRuntime->new( paths => $paths );
{
    my $buffer = '';
    local *STREAM;
    tie *STREAM, 'Developer::Dashboard::PageRuntime::StreamHandle', writer => sub { $buffer .= $_[0] if defined $_[0] };
    print STREAM "alpha", undef, "beta";
    printf STREAM "%s-%s", 'gamma', 'delta';
    close STREAM;
    untie *STREAM;
    is( $buffer, 'alphabetagamma-delta', 'stream handle forwards print and printf output chunks to the callback' );
}
{
    local *STREAM;
    tie *STREAM, 'Developer::Dashboard::PageRuntime::StreamHandle';
    print STREAM 'ignored-default-writer';
    close STREAM;
    untie *STREAM;
    pass('stream handle accepts the default no-op writer');
}
{
    my $streamed = '';
    my $stream_page = Developer::Dashboard::PageDocument->new( id => 'stream-direct' );
    my $stream_result = $runtime->stream_code_block(
        code          => 'print "streamed";',
        page          => $stream_page,
        source        => 'saved',
        state         => {},
        runtime_context => {},
        stdout_writer => sub { $streamed .= $_[0] if defined $_[0] },
    );
    is( $streamed, 'streamed', 'stream_code_block forwards printed stdout chunks directly' );
    is( $stream_result->{error}, '', 'stream_code_block leaves the trailing error text empty on success' );
}
{
    my $returned = '';
    my $stream_page = Developer::Dashboard::PageDocument->new( id => 'stream-return-writer' );
    my $stream_result = $runtime->stream_code_block(
        code            => 'return { ok => 1 };',
        page            => $stream_page,
        source          => 'saved',
        state           => {},
        runtime_context => {},
        return_writer   => sub { $returned .= $_[0] if defined $_[0] },
    );
    like( $returned, qr/ok => 1/, 'stream_code_block forwards structured return values through the optional return writer' );
    is( $stream_result->{error}, '', 'stream_code_block leaves the trailing error text empty when using a return writer' );
}
{
    my $stream_page = Developer::Dashboard::PageDocument->new( id => 'stream-default-writers' );
    my $stream_result = $runtime->stream_code_block(
        code            => 'return { ok => 1 };',
        page            => $stream_page,
        source          => 'saved',
        state           => {},
        runtime_context => {},
    );
    is_deeply( $stream_result->{returns}, [ { ok => 1 } ], 'stream_code_block works with the default no-op stream writers' );
}
ok( Developer::Dashboard::PageRuntime::_noop_writer('ignored'), '_noop_writer accepts ignored streamed chunks and answers keep-streaming' );
like( $runtime->_runtime_value_text( { ok => 1 } ), qr/ok => 1/, '_runtime_value_text renders structured runtime values' );
{
    my $saved_path = Developer::Dashboard::Zipper::saved_ajax_file_path(
        runtime_root => $paths->runtime_root,
        file         => 'coverage.json',
    );
    my @saved_command = $runtime->_saved_ajax_command( path => $saved_path );
    is_deeply(
        [ @saved_command[ 0, 1 ] ],
        [ $^X, '-MDeveloper::Dashboard::PageRuntime' ],
        '_saved_ajax_command defaults saved Ajax files without shebangs to the Perl bootstrap interpreter path through the in-module wrapper loader',
    );
    is( $saved_command[2], '-e', '_saved_ajax_command still launches the saved Ajax bootstrap through a Perl one-liner entrypoint' );
    like( $saved_command[3], qr/_run_saved_ajax_perl_file/, '_saved_ajax_command delegates to the in-module saved Ajax Perl file bootstrap' );
    my %saved_env = $runtime->_saved_ajax_env(
        path      => $saved_path,
        page      => 'coverage-page',
        type      => 'text',
        singleton => 'coverage-stream',
        params    => { a => '1 2', b => 'ok' },
    );
    is( $saved_env{DEVELOPER_DASHBOARD_AJAX_PAGE}, 'coverage-page', '_saved_ajax_env exposes the saved bookmark id' );
    is( $saved_env{DEVELOPER_DASHBOARD_AJAX_SINGLETON}, 'coverage-stream', '_saved_ajax_env exposes the saved bookmark singleton name' );
    like( $saved_env{DEVELOPER_DASHBOARD_AJAX_PARAMS}, qr/"a"\s*:\s*"1 2"/, '_saved_ajax_env encodes request params as JSON' );
    like( $saved_env{QUERY_STRING}, qr/a=1%202/, '_saved_ajax_env rebuilds a query string for child process use' );
    ok( !$saved_env{DEVELOPER_DASHBOARD_AJAX_PARAMS_FILE}, '_saved_ajax_env keeps small request params inline instead of spilling them to a temp file' );
}
{
    my $wrapper_source = Developer::Dashboard::PageRuntime->_saved_ajax_perl_wrapper;
    like( $wrapper_source, qr/sub params/, '_saved_ajax_perl_wrapper returns the saved Ajax bootstrap source' );
    like( $wrapper_source, qr/\A#line 1 "\(eval \d+\)"\n/, 'saved Ajax bootstrap source carries an eval source identity for coverage tools' );
    my $sandpit_source = Developer::Dashboard::PageRuntime->_sandpit_package_source('Local::Coverage::Sandpit');
    like( $sandpit_source, qr/\A#line 1 "\(eval \d+\)"\n/, 'generated CODE sandpit source carries an eval source identity for coverage tools' );

    my $saved_path = File::Spec->catfile( $paths->dashboards_root, 'ajax', 'wrapper-runtime.pl' );
    open my $fh, '>', $saved_path or die $!;
    print {$fh} <<'PERL';
print params()->{foo} . "\n";
print( ( $ENV{QUERY_STRING} || '' ) . "\n" );
print $0 . "\n";
my $stash_ref = stash( { seen => 'yes' } );
print $stash_ref->{seen} . "\n";
void( { void_seen => 'ok' } );
print stash('void_seen') . "\n";
PERL
    close $fh;

    my ( $params_fh, $params_path ) = tempfile();
    print {$params_fh} json_encode( { foo => 'from-file' } );
    close $params_fh or die $!;

    my ( $query_fh, $query_path ) = tempfile();
    print {$query_fh} "foo=from-file";
    close $query_fh or die $!;

    my ( $stdout, $stderr, $return_value ) = capture {
        local $ENV{DEVELOPER_DASHBOARD_AJAX_PARAMS} = '';
        local $ENV{DEVELOPER_DASHBOARD_AJAX_PARAMS_FILE} = $params_path;
        local $ENV{DEVELOPER_DASHBOARD_AJAX_QUERY_STRING_FILE} = $query_path;
        local $ENV{QUERY_STRING} = '';
        local $ENV{DEVELOPER_DASHBOARD_AJAX_SINGLETON} = 'coverage-wrapper';
        return Developer::Dashboard::PageRuntime->_run_saved_ajax_perl_file($saved_path);
    };
    is( $return_value, 1, '_run_saved_ajax_perl_file returns true after evaluating the saved Ajax Perl file' );
    is( $stderr, '', '_run_saved_ajax_perl_file keeps stderr empty for a successful saved Ajax Perl wrapper run' );
    like( $stdout, qr/^from-file$/m, '_run_saved_ajax_perl_file loads params from the file-backed JSON payload' );
    like( $stdout, qr/^foo=from-file$/m, '_run_saved_ajax_perl_file loads QUERY_STRING from the file-backed payload when needed' );
    like( $stdout, qr/^d2 ajax: coverage-wrapper$/m, '_run_saved_ajax_perl_file applies the saved Ajax singleton process title inside the wrapper' );
    like( $stdout, qr/^yes$/m, '_run_saved_ajax_perl_file keeps stash writes available to later wrapper code' );
    like( $stdout, qr/^ok$/m, '_run_saved_ajax_perl_file keeps void stash writes available to later wrapper code' );
}
is( $runtime->_quote_process_pattern_literal('name.+(test)?'), 'name\.\+\(test\)\?', '_quote_process_pattern_literal escapes regex metacharacters safely for singleton matching' );
eval { $runtime->_normalize_saved_ajax_singleton("bad\nname") };
like( "$@", qr/Invalid ajax singleton name/, '_normalize_saved_ajax_singleton rejects control characters' );
{
    my $shebang_file = File::Spec->catfile( $paths->dashboards_root, 'ajax', 'shebang-handler' );
    open my $fh, '>', $shebang_file or die $!;
    print {$fh} "#!/bin/sh\nprintf 'ok\\n'\n";
    close $fh;
    chmod 0700, $shebang_file or die $!;
    if ( $^O eq 'MSWin32' ) {
        # CreateProcess cannot execute a shebang file directly on Windows;
        # the command routes through the resolved POSIX shell instead, and
        # the script still runs.
        my @shebang_cmd = $runtime->_saved_ajax_command( path => $shebang_file );
        is( scalar @shebang_cmd, 2, '_saved_ajax_command routes shebang saved Ajax files through a shell on Windows' );
        like( $shebang_cmd[1], qr/shebang-handler\z/, '_saved_ajax_command passes the shebang file to the shell on Windows' );
        my ( $shebang_out, undef, $shebang_exit ) = capture { system @shebang_cmd; return $? >> 8; };
        is( $shebang_exit, 0, '_saved_ajax_command runs a shebang saved Ajax file through the shell on Windows' );
        is( $shebang_out, "ok\n", '_saved_ajax_command streams the shebang saved Ajax file output on Windows' );
    }
    else {
        is_deeply( [ $runtime->_saved_ajax_command( path => $shebang_file ) ], [ $shebang_file ], '_saved_ajax_command executes shebang saved Ajax files directly' );
    }
}
{
    my $saved_path = File::Spec->catfile( $paths->dashboards_root, 'ajax', 'process-runner.pl' );
    open my $fh, '>', $saved_path or die $!;
    print {$fh} "print qq{process-out\\n}; warn qq{process-err\\n}; if (\$^O eq 'MSWin32') { system 'cmd', '/d', '/c', 'echo child-out & echo child-err 1>&2'; } else { system 'sh', '-c', 'printf \"child-out\\\\n\"; printf \"child-err\\\\n\" >&2'; } die qq{process-die\\n};";
    close $fh;
    chmod 0700, $saved_path or die $!;
    my $streamed = '';
    my $stream_result = $runtime->stream_saved_ajax_file(
        path          => $saved_path,
        page          => 'coverage-page',
        type          => 'text',
        params        => { page => 'coverage-page', file => 'process-runner.pl', type => 'text' },
        stdout_writer => sub { $streamed .= $_[0] if defined $_[0] },
        stderr_writer => sub { $streamed .= $_[0] if defined $_[0] },
    );
    like( $streamed, qr/process-out/, 'stream_saved_ajax_file forwards direct perl stdout' );
    like( $streamed, qr/process-err/, 'stream_saved_ajax_file forwards direct perl stderr' );
    like( $streamed, qr/child-out/, 'stream_saved_ajax_file forwards child stdout' );
    like( $streamed, qr/child-err/, 'stream_saved_ajax_file forwards child stderr' );
    like( $streamed, qr/process-die/, 'stream_saved_ajax_file forwards uncaught perl die text' );
    ok( $stream_result->{exit_code} != 0, 'stream_saved_ajax_file reports the failing process exit code' );
}
{
    my $saved_path = File::Spec->catfile( $paths->dashboards_root, 'ajax', 'huge-params.pl' );
    open my $fh, '>', $saved_path or die $!;
    print {$fh} <<'PERL';
my $blob = params()->{blob} // '';
print "blob_length=" . length($blob) . "\n";
print "query_length=" . length( $ENV{QUERY_STRING} || '' ) . "\n";
print "params_file=" . ( $ENV{DEVELOPER_DASHBOARD_AJAX_PARAMS_FILE} || '' ) . "\n";
print "query_file=" . ( $ENV{DEVELOPER_DASHBOARD_AJAX_QUERY_STRING_FILE} || '' ) . "\n";
PERL
    close $fh or die $!;
    chmod 0700, $saved_path or die $!;

    my $huge_blob = 'x' x 250_000;
    my $streamed = '';
    my $stream_result = $runtime->stream_saved_ajax_file(
        path          => $saved_path,
        page          => 'coverage-page',
        type          => 'text',
        params        => {
            blob => $huge_blob,
            file => 'huge-params.pl',
            type => 'text',
        },
        stdout_writer => sub { $streamed .= $_[0] if defined $_[0] },
        stderr_writer => sub { $streamed .= $_[0] if defined $_[0] },
    );

    is( $stream_result->{exit_code}, 0, 'stream_saved_ajax_file accepts oversized saved-Ajax params without failing execve' );
    like( $streamed, qr/\bblob_length=250000\b/, 'stream_saved_ajax_file still passes oversized params to params()' );
    like( $streamed, qr/\bquery_length=250035\b/, 'stream_saved_ajax_file reconstructs an oversized QUERY_STRING for the child process from the temp file payload' );
    my ($params_file) = $streamed =~ /^params_file=(.+)$/m;
    my ($query_file)  = $streamed =~ /^query_file=(.+)$/m;
    ok( defined $params_file && $params_file ne '', 'stream_saved_ajax_file exposes a temp params file to the child process when params are oversized' );
    ok( defined $query_file && $query_file ne '', 'stream_saved_ajax_file exposes a temp query file to the child process when the query string is oversized' );
    ok( !-e $params_file, 'stream_saved_ajax_file cleans up the oversized params temp file after the child exits' );
    ok( !-e $query_file, 'stream_saved_ajax_file cleans up the oversized query temp file after the child exits' );
}
{
    my $saved_path = File::Spec->catfile( $paths->dashboards_root, 'ajax', 'huge-open3-failure.pl' );
    open my $fh, '>', $saved_path or die $!;
    print {$fh} "print qq{should not run\\n};";
    close $fh or die $!;
    chmod 0700, $saved_path or die $!;

    my @cleaned_paths;
    my $error = eval {
        no warnings 'redefine';
        local *Developer::Dashboard::PageRuntime::open3 = sub { die "synthetic open3 failure\n" };
        local *Developer::Dashboard::PageRuntime::_cleanup_saved_ajax_temp_files = sub {
            my ( $self, @paths ) = @_;
            push @cleaned_paths, @paths;
            for my $path (@paths) {
                next if !defined $path || $path eq '' || !-e $path;
                unlink $path or die "Unable to remove saved ajax temp file $path: $!";
            }
            return 1;
        };
        $runtime->stream_saved_ajax_file(
            path          => $saved_path,
            page          => 'coverage-page',
            type          => 'text',
            params        => {
                blob => ( 'x' x 250_000 ),
                file => 'huge-open3-failure.pl',
                type => 'text',
            },
            stdout_writer => sub { return 1 },
            stderr_writer => sub { return 1 },
        );
        return '';
    } || $@;
    like( $error, qr/synthetic open3 failure/, 'stream_saved_ajax_file surfaces open3 launch failures for oversized payloads' );
    is( scalar @cleaned_paths, 2, 'stream_saved_ajax_file still schedules both oversized temp files for cleanup when open3 dies before the child starts' );
    ok( !grep { defined $_ && $_ ne '' && -e $_ } @cleaned_paths, 'stream_saved_ajax_file cleans oversized temp files even when open3 fails before execution' );
}
{
    package Local::IdleSavedAjaxSelect;
    sub new {
        my ( $class, @handles ) = @_;
        return bless { handles => \@handles }, $class;
    }
    sub can_read { return () }
    sub count { return scalar @{ $_[0]{handles} } }
    sub handles { return @{ $_[0]{handles} } }
    sub remove { return 1 }
}
{
    my $saved_path = File::Spec->catfile( $paths->dashboards_root, 'ajax', 'idle-child-exit.pl' );
    open my $fh, '>', $saved_path or die $!;
    print {$fh} 'print "ajax-ok\n";';
    close $fh or die $!;
    chmod 0700, $saved_path or die $!;

    my $timed_out = 0;
    my $stream_result;
    my $error = '';
    my $streamed = '';
    {
        local $SIG{ALRM} = sub { die "timeout\n" };
        # The saved-ajax launcher loads PageRuntime twice before the
        # script prints anything (~8s cold on a fast machine, slower on
        # qemu), so a 5s alarm can fire on a legitimate slow load. The
        # alarm guards against an infinite stall; 15s still catches that.
        alarm 15;
        eval {
            no warnings 'redefine';
            local *IO::Select::new = sub { return Local::IdleSavedAjaxSelect->new( $_[1], $_[2] ) };
            $stream_result = $runtime->stream_saved_ajax_file(
                path          => $saved_path,
                page          => 'coverage-page',
                type          => 'text',
                params        => { page => 'coverage-page', file => 'idle-child-exit.pl', type => 'text' },
                stdout_writer => sub { $streamed .= $_[0] if defined $_[0]; return 1 },
                stderr_writer => sub { $streamed .= $_[0] if defined $_[0]; return 1 },
            );
            1;
        } or do {
            $error = $@ || '';
            $timed_out = $error =~ /timeout/ ? 1 : 0;
        };
        alarm 0;
    }

    ok( !$timed_out, 'stream_saved_ajax_file does not stall forever when the child has exited but IO::Select reports no ready handles' );
    is( $error, '', 'stream_saved_ajax_file finishes without surfacing an error in the idle-child exit case' );
    is( $stream_result->{exit_code}, 0, 'stream_saved_ajax_file still reports a clean exit when the idle-child exit guard breaks the stream loop' );
    is( $streamed, "ajax-ok\n", 'stream_saved_ajax_file still drains the final saved ajax stdout chunk after the idle-child exit guard notices process exit' );
}
{
    # The post-exit drain is a Unix-loop concept: on Windows
    # stream_saved_ajax_file takes the Windows _stream_saved_ajax_windows
    # branch instead, which has its own child-exit branch that calls
    # _drain_saved_ajax_post_exit_handles — so the stubbed drain returning
    # 0 produces a disconnect there too.
    # Windows disconnects are covered by the delegated-streamer tests below.
    my $saved_path = File::Spec->catfile( $paths->dashboards_root, 'ajax', 'post-exit-disconnect.pl' );
    open my $fh, '>', $saved_path or die $!;
    print {$fh} 'sleep 30;';
    close $fh or die $!;
    chmod 0700, $saved_path or die $!;

    my $stream_result;
    my $error = '';
    {
        no warnings 'redefine';
        local *IO::Select::new = sub { return Local::IdleSavedAjaxSelect->new( $_[1], $_[2] ) };
        local *Developer::Dashboard::PageRuntime::_saved_ajax_child_exited = sub {
            return ( 1, 0 );
        };
        local *Developer::Dashboard::PageRuntime::_drain_saved_ajax_post_exit_handles = sub {
            return 0;
        };
        eval {
            $stream_result = $runtime->stream_saved_ajax_file(
                path          => $saved_path,
                page          => 'coverage-page',
                type          => 'text',
                params        => { page => 'coverage-page', file => 'post-exit-disconnect.pl', type => 'text' },
                stdout_writer => sub { return 1 },
                stderr_writer => sub { return 1 },
            );
            1;
        } or do {
            $error = $@ || '';
        };
    }

    is( $error, '', 'stream_saved_ajax_file treats a post-exit writer disconnect as a handled disconnect instead of a fatal error' );
    ok( $stream_result->{disconnected}, 'stream_saved_ajax_file marks post-exit drain disconnects as disconnected runs' );
    is( $stream_result->{exit_code}, 0, 'stream_saved_ajax_file preserves the saved child status after a post-exit disconnect' );
}
{
    my $saved_path = File::Spec->catfile( $paths->dashboards_root, 'ajax', 'singleton-runner.pl' );
    open my $fh, '>', $saved_path or die $!;
    print {$fh} 'print qq{$0\n};';
    close $fh;
    chmod 0700, $saved_path or die $!;
    my @patterns;
    my $streamed = '';
    {
        no warnings 'redefine';
        local *Developer::Dashboard::RuntimeManager::_pkill_perl = sub {
            my ( $self, $pattern ) = @_;
            push @patterns, $pattern;
            return 1;
        };
        my $stream_result = $runtime->stream_saved_ajax_file(
            path          => $saved_path,
            page          => 'coverage-page',
            type          => 'text',
            params        => { page => 'coverage-page', file => 'singleton-runner.pl', type => 'text', singleton => 'FOOBAR' },
            stdout_writer => sub { $streamed .= $_[0] if defined $_[0] },
            stderr_writer => sub { $streamed .= $_[0] if defined $_[0] },
        );
        is( $stream_result->{exit_code}, 0, 'stream_saved_ajax_file succeeds when singleton replacement is enabled' );
    }
    is_deeply( \@patterns, ['^d2 ajax: FOOBAR$'], 'stream_saved_ajax_file kills matching singleton Ajax workers before starting a replacement' );
    like( $streamed, qr/^d2 ajax: FOOBAR$/m, 'stream_saved_ajax_file renames the saved Perl Ajax worker to the singleton process title' );
}
{
    my $saved_path = File::Spec->catfile( $paths->dashboards_root, 'ajax', 'stream-timing.pl' );
    open my $fh, '>', $saved_path or die $!;
    print {$fh} <<'PL';
$| = 1;
for (1..3) {
    print "tick$_";
    sleep 1;
}
PL
    close $fh;
    chmod 0700, $saved_path or die $!;
    my @chunks;
    my @times;
    my $start = time;
    my $stream_result = $runtime->stream_saved_ajax_file(
        path          => $saved_path,
        page          => 'coverage-page',
        type          => 'text',
        params        => { page => 'coverage-page', file => 'stream-timing.pl', type => 'text' },
        stdout_writer => sub {
            my ($chunk) = @_;
            return if !defined $chunk || $chunk eq '';
            push @chunks, $chunk;
            push @times, time - $start;
        },
        stderr_writer => sub { die "unexpected stderr chunk during timing stream test: $_[0]" if defined $_[0] && $_[0] ne '' },
    );
    # The launcher loads PageRuntime twice before the script prints
    # anything (~3s warm, ~8s cold, slower on qemu), so an absolute
    # bound on the first chunk depends on machine load speed, not on
    # streaming. Judge the chunks against this run's own end instead:
    # a batched implementation would deliver everything at $end with
    # zero inter-arrival, failing both assertions below.
    my $end = time - $start;
    is( $stream_result->{exit_code}, 0, 'stream_saved_ajax_file succeeds for timed saved ajax stream output' );
    is( join( '', @chunks ), 'tick1tick2tick3', 'stream_saved_ajax_file forwards all timed ajax stdout chunks in order' );
    ok( @times >= 2, 'stream_saved_ajax_file delivers multiple timed chunks before process exit' );
    ok( $times[0] < $end - 0.5, 'stream_saved_ajax_file forwards the first timed chunk before the saved ajax process finishes' );
    ok( $times[1] - $times[0] >= 0.5 && $times[1] - $times[0] < 2.0, 'stream_saved_ajax_file keeps forwarding later timed chunks during the long-running saved ajax process' );
}
{
    SKIP: {
    skip 'Devel::Cover cannot instrument threaded Windows pipe readers', 6
      if $INC{'Devel/Cover.pm'};
    my $saved_path = File::Spec->catfile( $paths->dashboards_root, 'ajax', 'windows-stream-timing.pl' );
    open my $fh, '>', $saved_path or die $!;
    print {$fh} <<'PL';
$| = 1;
for (1..3) {
    print "win-tick$_";
    sleep 1;
}
PL
    close $fh;
    chmod 0700, $saved_path or die $!;

    my @chunks;
    my @times;
    my $select_polls = 0;
    my $start = time;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::PageRuntime::is_windows = sub { return 1 };
        local *IO::Select::can_read = sub { $select_polls++; return () };
        my $stream_result = $runtime->stream_saved_ajax_file(
            path          => $saved_path,
            page          => 'coverage-page',
            type          => 'text',
            params        => { page => 'coverage-page', file => 'windows-stream-timing.pl', type => 'text' },
            stdout_writer => sub {
                my ($chunk) = @_;
                return if !defined $chunk || $chunk eq '';
                push @chunks, $chunk;
                push @times, time - $start;
            },
            stderr_writer => sub { die "unexpected stderr chunk during Windows stream test: $_[0]" if defined $_[0] && $_[0] ne '' },
        );
        is( $stream_result->{exit_code}, 0, 'Windows pipe reader returns the child exit code' );
    }
    # Same relative bounds as the Unix timing block above: the launcher
    # load makes an absolute 1.5s bound machine-dependent, while the
    # first chunk arriving well before the run ends and the ~1s
    # inter-arrival still prove the chunks stream as they are printed.
    my $end = time - $start;
    is( join( '', @chunks ), 'win-tick1win-tick2win-tick3',
        'Windows pipe reader forwards child output in order before process exit' );
    ok( @times >= 2, 'Windows pipe reader delivers multiple chunks before process exit' );
    ok( $times[0] < $end - 0.5, 'Windows pipe reader forwards the first chunk while the child is running' );
    ok( $times[1] - $times[0] >= 0.5 && $times[1] - $times[0] < 2.0, 'Windows pipe reader forwards later chunks while the child is running' );
    is( $select_polls, 0, 'Windows pipe reader does not depend on IO::Select readiness for pipes' );
    }
}
{
    my $saved_path = File::Spec->catfile( $paths->dashboards_root, 'ajax', 'windows-stream-delegation.pl' );
    open my $fh, '>', $saved_path or die $!;
    print {$fh} "exit 0;\n";
    close $fh;
    chmod 0700, $saved_path or die $!;

    my ( $called, $delegated_path, $delegated_result, $terminate_count );
    $delegated_result = { error => undef, disconnected => 0, terminated => 0 };
    my $result;
    {
        no warnings 'redefine';
        local *Developer::Dashboard::PageRuntime::is_windows = sub { return 1 };
        local *Developer::Dashboard::PageRuntime::_stream_saved_ajax_windows = sub {
            my ( $self, %args ) = @_;
            $called = 1;
            $delegated_path = $args{path};
            return $delegated_result;
        };
        local *Developer::Dashboard::PageRuntime::_terminate_saved_ajax_process = sub {
            my ( $self, $pid, $group, $status_ref ) = @_;
            $terminate_count++;
            $$status_ref = 9;
            return 1;
        };
        $result = $runtime->stream_saved_ajax_file(
            path   => $saved_path,
            page   => 'coverage-page',
            type   => 'text',
            params => { page => 'coverage-page', file => 'windows-stream-delegation.pl', type => 'text' },
        );
        ok( $called, 'stream_saved_ajax_file delegates Windows pipe handling to the reader helper' );
        is( $delegated_path, $saved_path, 'Windows reader receives the saved Ajax path' );
        is( $result->{exit_code}, 0, 'Windows reader delegation preserves the child exit status' );
        is( $result->{disconnected}, 0, 'Windows reader delegation returns a connected stream result' );

    $delegated_result = { error => undef, disconnected => 1, terminated => 1, terminated_status => 9 };
    $result = $runtime->stream_saved_ajax_file(
        path   => $saved_path,
        page   => 'coverage-page',
        type   => 'text',
        params => { page => 'coverage-page', file => 'windows-stream-delegation.pl', type => 'text' },
    );
        ok( $result->{disconnected}, 'Windows caller preserves a streamer-reported client disconnect' );
        is( $result->{exit_code}, 0, 'Windows caller uses the streamer termination status when no saved status exists' );

    $delegated_result = { error => undef, disconnected => 1, terminated => 0 };
    $result = $runtime->stream_saved_ajax_file(
        path   => $saved_path,
        page   => 'coverage-page',
        type   => 'text',
        params => { page => 'coverage-page', file => 'windows-stream-delegation.pl', type => 'text' },
    );
        is( $terminate_count, 1, 'Windows caller terminates a disconnected worker when the reader did not terminate it' );
        ok( $result->{disconnected}, 'Windows caller keeps the disconnect result after caller-side termination' );

    $delegated_result = { error => "synthetic stream failure\n", disconnected => 0, terminated => 0 };
    my $stream_error = eval {
        $runtime->stream_saved_ajax_file(
            path   => $saved_path,
            page   => 'coverage-page',
            type   => 'text',
            params => { page => 'coverage-page', file => 'windows-stream-delegation.pl', type => 'text' },
        );
        '';
    };
    $stream_error = $@ if $@;
        like( $stream_error, qr/synthetic stream failure/, 'Windows caller reports a fatal reader error' );
        is( $terminate_count, 2, 'Windows caller terminates the worker after a fatal reader error' );

        $delegated_result = { error => "reader already stopped the child\n", disconnected => 0, terminated => 1 };
        $stream_error = eval {
            $runtime->stream_saved_ajax_file(
                path   => $saved_path,
                page   => 'coverage-page',
                type   => 'text',
                params => { page => 'coverage-page', file => 'windows-stream-delegation.pl', type => 'text' },
            );
            '';
        };
        $stream_error = $@ if $@;
        like( $stream_error, qr/reader already stopped the child/,
            'Windows caller preserves fatal reader errors after reader-side termination' );
        is( $terminate_count, 2, 'Windows caller does not terminate a worker stopped by the reader' );
    }
}
{
    my $error = eval {
        $runtime->_stream_saved_ajax_windows( pid => 0, stdout => 1, stderr => 1 );
        '';
    };
    $error = $@ if $@;
    like( $error, qr/Missing saved ajax worker pid/, 'Windows reader rejects a missing worker pid' );

    $error = eval {
        $runtime->_stream_saved_ajax_windows( pid => 123, stderr => 1 );
        '';
    };
    $error = $@ if $@;
    like( $error, qr/Missing saved ajax stdout handle/, 'Windows reader rejects a missing stdout handle' );

    $error = eval {
        $runtime->_stream_saved_ajax_windows( pid => 123, stdout => 1 );
        '';
    };
    $error = $@ if $@;
    like( $error, qr/Missing saved ajax stderr handle/, 'Windows reader rejects a missing stderr handle' );
}
{
    pipe my $stdout_read, my $stdout_write or die "Unable to create default-writer stdout pipe: $!";
    pipe my $stderr_read, my $stderr_write or die "Unable to create default-writer stderr pipe: $!";
    print {$stdout_write} 'default-writer-output' or die "Unable to write default-writer stdout: $!";
    print {$stderr_write} 'default-writer-error' or die "Unable to write default-writer stderr: $!";
    close $stdout_write or die "Unable to close default-writer stdout: $!";
    close $stderr_write or die "Unable to close default-writer stderr: $!";

    my ( $result, $terminated_pid );
    {
        no warnings qw(redefine once);
        local *Developer::Dashboard::PageRuntime::_terminate_saved_ajax_process = sub {
            my ( $self, $pid, $group, $status_ref ) = @_;
            $terminated_pid = $pid;
            $$status_ref = 9;
            return 1;
        };

        $result = $runtime->_stream_saved_ajax_windows(
            pid    => 123,
            stdout => $stdout_read,
            stderr => $stderr_read,
        );
    }
    is( $result->{error}, '', 'Windows reader completes with its default no-op output writers' );
    # The default writer accepts every chunk, so leaving the writers out is
    # not a client disconnect and must not get the worker terminated.
    ok( !$result->{disconnected}, 'default no-op writer does not signal a disconnected output stream' );
    is( $terminated_pid, undef, 'Windows reader leaves the worker alone when the default writer accepts output' );
}
{
    pipe my $stdout_read, my $stdout_write or die "Unable to create bad-fd stdout pipe: $!";
    pipe my $stderr_read, my $stderr_write or die "Unable to create bad-fd stderr pipe: $!";
    close $stdout_write or die "Unable to close bad-fd stdout writer: $!";
    close $stderr_write or die "Unable to close bad-fd stderr writer: $!";
    my $stdout_fd = fileno($stdout_read);
    defined $stdout_fd or die 'Unable to inspect bad-fd stdout descriptor';
    POSIX::close($stdout_fd) == 0 or die "Unable to invalidate stdout descriptor: $!";

    my ( $result, @reported_errors, @warnings );
    {
        no warnings qw(redefine once);
        local $SIG{__WARN__} = sub { push @warnings, @_ };

        $result = $runtime->_stream_saved_ajax_windows(
            pid           => 124,
            path          => 'bad-descriptor.pl',
            stdout        => $stdout_read,
            stderr        => $stderr_read,
            stdout_writer => sub { return 1 },
            stderr_writer => sub { push @reported_errors, $_[0]; return 1 },
        );
    }
    like( $reported_errors[0], qr/Unable to read ajax stream for bad-descriptor[.]pl: /,
        'Windows reader reports a system pipe-read error to the stderr writer' );
    is( $result->{error}, '', 'a reported pipe-read error does not become a stream failure' );
    is_deeply( \@warnings, [], 'pipe-read error reporting does not emit Perl warnings' );
}
{
    # The write ends stay open so the pipes are idle (no data, no EOF) while
    # the child is still running: the reader must poll the child state
    # instead of draining. The mocked exit closes the write ends, as a real
    # exiting child would, so the post-exit drain can retire the pipes.
    pipe my $stdout_read, my $stdout_write or die "Unable to create repeated-poll stdout pipe: $!";
    pipe my $stderr_read, my $stderr_write or die "Unable to create repeated-poll stderr pipe: $!";

    my $result;
    my $poll_count = 0;
    {
        no warnings qw(redefine once);
        local *Developer::Dashboard::PageRuntime::_saved_ajax_child_exited = sub {
            $poll_count++;
            return ( 0, undef ) if $poll_count < 3;
            close $stdout_write or die "Unable to close repeated-poll stdout on child exit: $!";
            close $stderr_write or die "Unable to close repeated-poll stderr on child exit: $!";
            return ( 1, 0 );
        };

        $result = $runtime->_stream_saved_ajax_windows(
            pid    => 127,
            stdout => $stdout_read,
            stderr => $stderr_read,
        );
    }
    is( $poll_count, 3, 'Windows reader handles a running child, its exit, and a repeated exit poll' );
    is( $result->{saved_status}, 0, 'Windows reader retains the first saved child status' );
}
{
    pipe my $stdout_read, my $stdout_write or die "Unable to create interrupted-read stdout pipe: $!";
    pipe my $stderr_read, my $stderr_write or die "Unable to create interrupted-read stderr pipe: $!";
    print {$stdout_write} 'retry-after-eintr' or die "Unable to write interrupted-read stdout: $!";
    close $stdout_write or die "Unable to close interrupted-read stdout: $!";
    close $stderr_write or die "Unable to close interrupted-read stderr: $!";

    my ( @chunks, $result );
    my $read_calls = 0;
    {
        no warnings qw(redefine once);
        my $read_pipe = \&Developer::Dashboard::PageRuntime::_stream_sysread;
        local *Developer::Dashboard::PageRuntime::_stream_sysread = sub {
            my ( $self, $reader, $chunk_ref ) = @_;
            if ( ++$read_calls == 1 ) {
                $! = EINTR;
                return;
            }
            return $read_pipe->(@_);
        };

        $result = $runtime->_stream_saved_ajax_windows(
            pid           => 128,
            stdout        => $stdout_read,
            stderr        => $stderr_read,
            stdout_writer => sub { push @chunks, $_[0]; return 1 },
            stderr_writer => sub { return 1 },
        );
    }
    is( join( '', @chunks ), 'retry-after-eintr', 'Windows reader retries a pipe read interrupted by a signal' );
    cmp_ok( $read_calls, '>=', 3, 'Windows reader resumes reading after the interrupted system call' );
    is( $result->{error}, '', 'an interrupted read does not become a stream error' );
}
{
    pipe my $stdout_read, my $stdout_write or die "Unable to create undefined-writer stdout pipe: $!";
    pipe my $stderr_read, my $stderr_write or die "Unable to create undefined-writer stderr pipe: $!";
    close $stdout_write or die "Unable to close undefined-writer stdout: $!";
    close $stderr_write or die "Unable to close undefined-writer stderr: $!";

    my $result;
    {
        no warnings qw(redefine once);

        $result = $runtime->_stream_saved_ajax_windows(
            pid           => 126,
            stdout        => $stdout_read,
            stderr        => $stderr_read,
            stdout_writer => sub { return undef },
            stderr_writer => sub { return 1 },
        );
    }
    is( $result->{disconnected}, 0, 'an undefined writer result is not treated as an explicit disconnect' );
    is( $result->{error}, '', 'an undefined writer result leaves stream errors empty' );
}
{
    pipe my $stdout_read, my $stdout_write or die "Unable to create mock Windows stdout pipe: $!";
    pipe my $stderr_read, my $stderr_write or die "Unable to create mock Windows stderr pipe: $!";
    print {$stdout_write} 'mocked-windows-output' or die "Unable to write mock Windows stdout: $!";
    close $stdout_write or die "Unable to close mock Windows stdout: $!";
    close $stderr_write or die "Unable to close mock Windows stderr: $!";

    my ( @chunks, @errors );
    my $result = $runtime->_stream_saved_ajax_windows(
        pid           => 12345,
        path          => 'mocked-windows-stream.pl',
        stdout        => $stdout_read,
        stderr        => $stderr_read,
        stdout_writer => sub { push @chunks, $_[0]; return 1 },
        stderr_writer => sub { push @errors, $_[0]; return 1 },
    );
    is( join( '', @chunks ), 'mocked-windows-output', 'Windows reader forwards pipe bytes to the stdout writer' );
    is_deeply( \@errors, [], 'Windows reader does not report stderr data for an empty stderr pipe' );
    is( $result->{disconnected}, 0, 'Windows reader completes normally when both pipes close' );
    is( $result->{error}, '', 'Windows reader returns an empty error after a normal stream' );
}
{
    # Both pipes carry real data: the reader must forward stdout bytes to
    # the stdout writer and stderr bytes to the stderr writer, in order,
    # with no fatal error. (The queued-event injection this block used to
    # exercise no longer exists: there is no reader-thread event queue.)
    pipe my $stdout_read, my $stdout_write or die "Unable to create queued Windows stdout pipe: $!";
    pipe my $stderr_read, my $stderr_write or die "Unable to create queued Windows stderr pipe: $!";
    print {$stdout_write} 'out' or die "Unable to write queued Windows stdout: $!";
    print {$stderr_write} 'err' or die "Unable to write queued Windows stderr: $!";
    close $stdout_write or die "Unable to close queued Windows stdout: $!";
    close $stderr_write or die "Unable to close queued Windows stderr: $!";

    my ( @stdout_chunks, @stderr_chunks );
    my $result = $runtime->_stream_saved_ajax_windows(
        pid           => 34567,
        stdout        => $stdout_read,
        stderr        => $stderr_read,
        stdout_writer => sub { push @stdout_chunks, $_[0]; return 1 },
        stderr_writer => sub { push @stderr_chunks, $_[0]; return 1 },
    );
    is( join( '', @stdout_chunks ), 'out', 'Windows reader forwards stdout pipe data to the stdout writer' );
    is( join( '', @stderr_chunks ), 'err', 'Windows reader forwards non-stdout pipe data to the stderr writer' );
    is( $result->{disconnected}, 0, 'Windows reader completes normally when both pipes close' );
    is( $result->{error}, '', 'Windows reader reports no fatal error for a two-pipe stream' );
}
{
    pipe my $stdout_read, my $stdout_write or die "Unable to create writer-error Windows stdout pipe: $!";
    pipe my $stderr_read, my $stderr_write or die "Unable to create writer-error Windows stderr pipe: $!";
    print {$stdout_write} 'data' or die "Unable to write writer-error Windows stdout: $!";
    close $stdout_write or die "Unable to close writer-error Windows stdout: $!";
    close $stderr_write or die "Unable to close writer-error Windows stderr: $!";

    my ( $terminated_pid, $result );
    {
        no warnings qw(redefine once);
        local *Developer::Dashboard::PageRuntime::_terminate_saved_ajax_process = sub {
            my ( $self, $pid, $group, $status_ref ) = @_;
            $terminated_pid = $pid;
            $$status_ref = 11;
            return 1;
        };

        $result = $runtime->_stream_saved_ajax_windows(
            pid           => 56789,
            path          => 'writer-error-windows-stream.pl',
            stdout        => $stdout_read,
            stderr        => $stderr_read,
            stdout_writer => sub { die "Windows writer exploded\n" },
            stderr_writer => sub { return 1 },
        );
    }
    like( $result->{error}, qr/Windows writer exploded/, 'Windows reader reports a writer exception' );
    is( $terminated_pid, 56789, 'Windows reader terminates the child after a writer exception' );
    is( $result->{terminated_status}, 11, 'Windows reader retains the terminated child status after a writer exception' );
}
{
    pipe my $stdout_read, my $stdout_write or die "Unable to create disconnect Windows stdout pipe: $!";
    pipe my $stderr_read, my $stderr_write or die "Unable to create disconnect Windows stderr pipe: $!";
    print {$stdout_write} 'disconnect-now' or die "Unable to write disconnect Windows stdout: $!";
    close $stdout_write or die "Unable to close disconnect Windows stdout: $!";
    close $stderr_write or die "Unable to close disconnect Windows stderr: $!";

    my ( $terminated_pid, @chunks );
    my $result;
    {
        no warnings qw(redefine once);
        local *Developer::Dashboard::PageRuntime::_terminate_saved_ajax_process = sub {
            my ( $self, $pid, $group, $status_ref ) = @_;
            $terminated_pid = $pid;
            $$status_ref = 9;
            return 1;
        };

        $result = $runtime->_stream_saved_ajax_windows(
            pid           => 23456,
            path          => 'disconnect-windows-stream.pl',
            stdout        => $stdout_read,
            stderr        => $stderr_read,
            stdout_writer => sub { push @chunks, $_[0]; return 0 },
            stderr_writer => sub { return 1 },
        );
    }
    is( join( '', @chunks ), 'disconnect-now', 'Windows reader delivers the pending chunk before disconnect cleanup' );
    is( $result->{disconnected}, 1, 'Windows reader marks a failed stream writer as disconnected' );
    is( $terminated_pid, 23456, 'Windows reader terminates the child after the writer disconnects' );
    is( $result->{terminated_status}, 9, 'Windows reader preserves the child status returned by termination' );
}
{
    my $saved_path = File::Spec->catfile( $paths->dashboards_root, 'ajax', 'disconnect-runner.pl' );
    open my $fh, '>', $saved_path or die $!;
    print {$fh} <<'PL';
$SIG{TERM} = sub { exit 0 };
print "$$\n";
while (1) {
    print "tick\n";
    sleep 1;
}
PL
    close $fh;
    chmod 0700, $saved_path or die $!;
    my $child_pid;
    my $stream_result = $runtime->stream_saved_ajax_file(
        path          => $saved_path,
        page          => 'coverage-page',
        type          => 'text',
        params        => { page => 'coverage-page', file => 'disconnect-runner.pl', type => 'text', singleton => 'FOOBAR' },
        stdout_writer => sub {
            my ($chunk) = @_;
            if ( !defined $child_pid && defined $chunk && $chunk =~ /(\d+)/ ) {
                $child_pid = $1 + 0;
            }
            return 0;
        },
        stderr_writer => sub { return 0 },
    );
    ok( $stream_result->{disconnected}, 'stream_saved_ajax_file marks the run as disconnected when the stream writer closes early' );
    ok( defined $child_pid, 'disconnect test captures the saved ajax worker pid from the first streamed chunk' );
    # Termination is asserted through process_exited, not kill( 0, ... ):
    # on Windows kill(0) is an existence probe - it opens the process
    # object, which lives until the last handle to it closes anywhere in
    # the system, so a worker the product has already terminated and
    # confirmed exited (through process_exited, inside its own grace
    # window) still reads as existing for a variable while afterwards.
    # Evidence: builds 658 and 412 failed this assertion on the Windows
    # sandbox leg - 412 solo, on a free box - while the probe runs on
    # that box showed process_exited true at the instant
    # stream_saved_ajax_file returned and kill(0) flipping only 0.454
    # and 0.536 seconds later idle, 0.011 under load: the same drain
    # class as the GoRoutine shape. process_exited measures completion
    # directly, and its own pins (t/232, both directions) keep the
    # probe honest.
    ok( Developer::Dashboard::GoRoutine::process_exited($child_pid), 'stream_saved_ajax_file terminates the saved ajax worker when the browser stream disconnects' );
}
{
    my $saved_path = File::Spec->catfile( $paths->dashboards_root, 'ajax', 'writer-error-runner.pl' );
    open my $fh, '>', $saved_path or die $!;
    print {$fh} <<'PL';
$SIG{TERM} = sub { exit 0 };
print "$$\n";
while (1) {
    print "tick\n";
    sleep 1;
}
PL
    close $fh;
    chmod 0700, $saved_path or die $!;
    my $child_pid;
    my $chunks = 0;
    my $error = eval {
        $runtime->stream_saved_ajax_file(
            path          => $saved_path,
            page          => 'coverage-page',
            type          => 'text',
            params        => { page => 'coverage-page', file => 'writer-error-runner.pl', type => 'text' },
            stdout_writer => sub {
                my ($chunk) = @_;
                if ( !defined $child_pid && defined $chunk && $chunk =~ /(\d+)/ ) {
                    $child_pid = $1 + 0;
                }
                $chunks++;
                die "writer exploded\n" if $chunks > 1;
                return 1;
            },
            stderr_writer => sub { return 1 },
        );
        return '';
    } || $@;
    like( $error, qr/writer exploded/, 'stream_saved_ajax_file surfaces non-disconnect writer failures instead of suppressing them' );
    ok( defined $child_pid, 'writer failure test captures the saved ajax worker pid from the first streamed chunk' );
    for ( 1 .. 20 ) {
        my $reaped = waitpid( $child_pid, WNOHANG );
        last if $reaped == $child_pid || !kill 0, $child_pid;
        select undef, undef, undef, 0.1;
    }
    my $writer_reaped = waitpid( $child_pid, WNOHANG );
    ok( $writer_reaped == $child_pid || !kill( 0, $child_pid ), 'stream_saved_ajax_file terminates the saved ajax worker after a non-disconnect writer failure' );
    waitpid( $child_pid, 0 ) if $writer_reaped != $child_pid;
}
{
    my $stdout_chunk = '';
    pipe my $stdout_reader, my $stdout_writer_handle or die $!;
    print {$stdout_writer_handle} 'chunk-out';
    close $stdout_writer_handle;
    my $select = IO::Select->new($stdout_reader);
    $runtime->_drain_saved_ajax_ready_handle(
        fh            => $stdout_reader,
        path          => 'stdout-path',
        select        => $select,
        stdout        => $stdout_reader,
        stdout_writer => sub { $stdout_chunk .= $_[0] if defined $_[0] },
        stderr_writer => sub { die "unexpected stderr callback" },
    );
    is( $stdout_chunk, 'chunk-out', '_drain_saved_ajax_ready_handle forwards stdout chunks to the stdout writer' );
}
{
    my $stderr_chunk = '';
    pipe my $stdout_reader, my $stdout_writer_handle or die $!;
    pipe my $stderr_reader, my $stderr_writer_handle or die $!;
    print {$stderr_writer_handle} 'chunk-err';
    close $stderr_writer_handle;
    close $stdout_writer_handle;
    my $select = IO::Select->new($stderr_reader);
    $runtime->_drain_saved_ajax_ready_handle(
        fh            => $stderr_reader,
        path          => 'stderr-path',
        select        => $select,
        stdout        => $stdout_reader,
        stdout_writer => sub { die "unexpected stdout callback" },
        stderr_writer => sub { $stderr_chunk .= $_[0] if defined $_[0] },
    );
    is( $stderr_chunk, 'chunk-err', '_drain_saved_ajax_ready_handle forwards non-stdout chunks to the stderr writer' );
}
{
    my $stderr_chunk = '';
    pipe my $fh, my $writer_handle or die $!;
    close $writer_handle;
    my $select = IO::Select->new($fh);
    {
        no warnings 'redefine';
        local *Developer::Dashboard::PageRuntime::_stream_sysread = sub {
            $! = EINTR;
            return undef;
        };
        $runtime->_drain_saved_ajax_ready_handle(
            fh            => $fh,
            path          => 'eintr-path',
            select        => $select,
            stdout        => $fh,
            stdout_writer => sub { die "unexpected stdout callback" },
            stderr_writer => sub { $stderr_chunk .= $_[0] if defined $_[0] },
        );
    }
    is( $stderr_chunk, '', '_drain_saved_ajax_ready_handle quietly retries EINTR reads without surfacing an error chunk' );
}
{
    my $stderr_chunk = '';
    pipe my $fh, my $writer_handle or die $!;
    close $writer_handle;
    my $select = IO::Select->new($fh);
    {
        no warnings 'redefine';
        local *Developer::Dashboard::PageRuntime::_stream_sysread = sub {
            $! = EIO;
            return undef;
        };
        $runtime->_drain_saved_ajax_ready_handle(
            fh            => $fh,
            path          => 'error-path',
            select        => $select,
            stdout        => $fh,
            stdout_writer => sub { die "unexpected stdout callback" },
            stderr_writer => sub { $stderr_chunk .= $_[0] if defined $_[0] },
        );
    }
    like( $stderr_chunk, qr/Unable to read ajax stream for error-path/, '_drain_saved_ajax_ready_handle surfaces real read errors through the stderr writer' );
}
{
    ok( $runtime->_looks_like_stream_disconnect_error(), '_looks_like_stream_disconnect_error treats empty errors as disconnect-like shutdowns' );
    ok( $runtime->_looks_like_stream_disconnect_error("Broken pipe\n"), '_looks_like_stream_disconnect_error recognizes broken-pipe disconnect errors' );
    ok( !$runtime->_looks_like_stream_disconnect_error("writer exploded\n"), '_looks_like_stream_disconnect_error does not hide unrelated writer failures' );
}
{
    pipe my $select_reader, my $select_writer or die $!;
    pipe my $extra_reader, my $extra_writer or die $!;
    my $select = IO::Select->new($select_reader);
    ok( $runtime->_close_saved_ajax_streams( $select, $select_reader, $extra_reader, $extra_writer ), '_close_saved_ajax_streams returns true after closing active handles' );
    ok( !defined fileno($select_reader), '_close_saved_ajax_streams closes handles still tracked by the select set' );
    ok( !defined fileno($extra_reader), '_close_saved_ajax_streams closes extra read handles passed outside the select set' );
    ok( !defined fileno($extra_writer), '_close_saved_ajax_streams closes extra write handles passed outside the select set' );
}
{
    my $class_page = Developer::Dashboard::PageDocument->new( layout => { body => 'plain body' } );
    my $prepared_class = Developer::Dashboard::PageRuntime->prepare_page(
        page            => $class_page,
        runtime_context => {},
    );
    is( $prepared_class->{layout}{body}, 'plain body', 'prepare_page also works when called as a class method' );
}
{
    my $eval_page = Developer::Dashboard::PageDocument->new(
        layout => { body => 'prefix-[% eval("print qq{inline-eval};") %]-suffix' },
    );
    my $prepared_eval = $runtime->prepare_page(
        page            => $eval_page,
        source          => 'saved',
        runtime_context => {},
    );
    is( $prepared_eval->{layout}{body}, 'prefix-inline-eval-suffix', 'prepare_page eval helper can run inline Perl blocks and inject stdout into HTML' );
}
{
    my $empty_page = Developer::Dashboard::PageDocument->new;
    my $class_runtime = Developer::Dashboard::PageRuntime->run_code_blocks( page => $empty_page );
    is_deeply( $class_runtime, { outputs => [], errors => [] }, 'run_code_blocks also works when called as a class method with no code blocks' );
}
{
    my $sandpit = $runtime->_new_sandpit();
    ok( $sandpit->{package}, '_new_sandpit creates a package even when called with default state and runtime context' );
    ok( !$runtime->_destroy_sandpit('not-a-sandpit'), '_destroy_sandpit returns quietly for invalid inputs' );
    $runtime->_destroy_sandpit($sandpit);
}
my $prepared = $runtime->prepare_page(
    page => $modern_page,
    source => 'saved',
    runtime_context => {
        cwd    => $project,
        params => { filter => 'applied' },
    },
);
like( $prepared->{layout}{body}, qr/Modern/, 'Template Toolkit renders HTML with stash access' );
like( $prepared->{layout}{body}, qr/\Q$home\E/, 'Template Toolkit method helper can call namespaced runtime methods' );
ok( !exists $prepared->{layout}{form_tt} || !defined $prepared->{layout}{form_tt} || $prepared->{layout}{form_tt} eq '', 'prepare_page leaves removed FORM.TT layout empty' );
ok( !exists $prepared->{layout}{form} || !defined $prepared->{layout}{form} || $prepared->{layout}{form} eq '', 'prepare_page leaves removed FORM layout empty' );
like( join( '', @{ $prepared->{meta}{runtime_outputs} } ), qr/MODERN/, 'prepare_page executes CODE blocks and captures stdout' );

my $tt_error_page = Developer::Dashboard::PageDocument->new(
    layout => { body => '[% THROW boom "bad" %]' },
);
$runtime->prepare_page( page => $tt_error_page, source => 'saved', runtime_context => {} );
is( $tt_error_page->{layout}{body}, '', 'prepare_page clears the failed template body when Template Toolkit parsing fails' );
like( join( '', @{ $tt_error_page->{meta}{runtime_errors} || [] } ), qr/boom error - bad|THROW boom|parse error|unexpected/i, 'prepare_page records a visible Template Toolkit runtime error for unsupported directives' );
is( $runtime->_system_context( runtime_context => {}, source => '' )->{cwd}, '.', '_system_context defaults cwd when omitted' );
is( Developer::Dashboard::Web::App::_escape_html('<x>'), '&lt;x&gt;', '_escape_html escapes HTML markup' );

my $auth = Developer::Dashboard::Auth->new( files => $files, paths => $paths );
my $sessions = Developer::Dashboard::SessionStore->new( paths => $paths );
my $app = Developer::Dashboard::Web::App->new(
    auth     => $auth,
    pages    => $pages,
    sessions => $sessions,
    runtime  => $runtime,
);

my $saved_file = Developer::Dashboard::PageDocument->new(
    id     => 'legacy-page',
    title  => 'Legacy Page',
    layout => { body => 'legacy body' },
);
$pages->save_page($saved_file);

is( $app->handle( path => '/marked.min.js', remote_addr => '127.0.0.1', headers => { host => '127.0.0.1' } )->[0], 200, 'web app serves marked shim' );
is( $app->handle( path => '/tiff.min.js', remote_addr => '127.0.0.1', headers => { host => '127.0.0.1' } )->[0], 200, 'web app serves tiff shim' );
is( $app->handle( path => '/loading.webp', remote_addr => '127.0.0.1', headers => { host => '127.0.0.1' } )->[0], 200, 'web app serves loading image shim' );
is( $app->marked_js_response()->[0], 200, 'direct marked shim response returns success' );
is( $app->tiff_js_response()->[0], 200, 'direct tiff shim response returns success' );
is( $app->loading_image_response()->[0], 200, 'direct loading image response returns success' );
{
    my $fake_dist_root = tempdir( CLEANUP => 1 );
    my $fake_asset_dir = File::Spec->catdir( $fake_dist_root, 'public', 'js' );
    make_path($fake_asset_dir);
    my $fake_asset = File::Spec->catfile( $fake_asset_dir, 'dist-only.js' );
    open my $fh, '>', $fake_asset or die "Unable to write fake dist asset: $!";
    print {$fh} "console.log('dist only');\n";
    close $fh;

    local $Developer::Dashboard::Web::App::MODULE_SOURCE_PATH
      = File::Spec->catfile( $fake_dist_root, 'isolated', 'lib', 'Developer', 'Dashboard', 'Web', 'App.pm' );
    no warnings 'redefine';
    local *Developer::Dashboard::Web::App::dist_dir = sub {
        my ($dist_name) = @_;
        is( $dist_name, 'Developer-Dashboard', 'bundled asset lookup queries the expected dist name' );
        return $fake_dist_root;
    };
    my $dist_asset = Developer::Dashboard::Web::App::_bundled_public_asset_path( 'js', 'dist-only.js' );
    is( $dist_asset, $fake_asset, 'bundled asset lookup falls back to the installed dist share directory when the repo share tree is absent' );
}

my $login_user = $auth->add_user( username => 'helperx', password => 'helper-pass-123' );
ok( $login_user->{username}, 'helper user can be created for login flow coverage' );
my ( $login_code, undef, undef, $login_headers ) = @{ $app->handle(
    path        => '/login',
    method      => 'POST',
    body        => form_body( username => 'helperx', password => 'helper-pass-123' ),
    remote_addr => '10.0.0.2',
    headers     => { host => 'localhost:7890' },
) };
is( $login_code, 302, 'helper login returns a redirect response' );
like( $login_headers->{'Set-Cookie'}, qr/dashboard_session=/, 'helper login returns a session cookie' );

my $session_cookie = $login_headers->{'Set-Cookie'};
my ($logout_code, undef, undef, $logout_headers) = @{ $app->handle(
    path        => '/logout',
    query       => '',
    remote_addr => '10.0.0.2',
    headers     => { host => 'localhost:7890', cookie => $session_cookie },
) };
is( $logout_code, 302, 'logout returns a redirect response' );
like( $logout_headers->{'Set-Cookie'}, qr/Max-Age=0/, 'logout expires the session cookie' );

{
    open my $fh, '>', $pages->page_file('legacy-forward') or die $!;
    print {$fh} '/app/legacy-page';
    close $fh;
}
is( $app->handle( path => '/app/legacy-forward', query => '', remote_addr => '127.0.0.1', headers => { host => '127.0.0.1' } )->[0], 200, 'legacy app forwarding handles saved url bookmarks' );

done_testing;

__END__

=head1 NAME

12-legacy-helper-coverage.t - targeted legacy helper and runtime coverage tests

=head1 DESCRIPTION

This test drives the remaining legacy compatibility helpers and runtime paths
needed to keep the active library coverage high after the bookmark-model reset.
It also guards the eval source identity on generated CODE and saved-Ajax
bootstrap strings so Devel::Cover does not misattribute dynamic statements to
the static C<PageRuntime.pm> source map. Its Windows streaming cases also
exercise chunk delivery, interrupted pipe reads, explicit read errors, and
child termination and reader joining after disconnect or writer failure.

=for comment FULL-POD-DOC START

=head1 PURPOSE

This test is the executable regression contract for the hard-to-hit branches that keep library coverage honest. Read it when you need to understand the real fixture setup, assertions, and failure modes for this slice of the repository instead of guessing from the module names alone.

=head1 WHY IT EXISTS

It exists because the hard-to-hit branches that keep library coverage honest has enough moving parts that a code-only review can miss real regressions. Keeping those expectations in a dedicated test file makes the TDD loop, coverage loop, and release gate concrete.

=head1 WHEN TO USE

Use this file when changing the hard-to-hit branches that keep library coverage honest, when a focused CI failure points here, or when you want a faster regression loop than running the entire suite.

=head1 HOW TO USE

Run it directly with C<prove -lv t/12-legacy-helper-coverage.t> while iterating, then keep it green under C<prove -lr t> and the coverage runs before release. 

=head1 WHAT USES IT

Developers during TDD, the full C<prove -lr t> suite, the coverage gates, and the release verification loop all rely on this file to keep this behavior from drifting.

=head1 EXAMPLES

Example 1:

  prove -lv t/12-legacy-helper-coverage.t

Run the focused regression test by itself while you are changing the behavior it owns.

Example 2:

  HARNESS_PERL_SWITCHES=-MDevel::Cover prove -lv t/12-legacy-helper-coverage.t

Exercise the same focused test while collecting coverage for the library code it reaches.

Example 3:

  prove -lr t

Put the focused fix back through the whole repository suite before calling the work finished.

=for comment FULL-POD-DOC END

=cut
