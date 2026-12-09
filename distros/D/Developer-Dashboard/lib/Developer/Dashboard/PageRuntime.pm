package Developer::Dashboard::PageRuntime;

use strict;
use warnings;

our $VERSION = '6.43';

use Capture::Tiny qw(capture);
use Developer::Dashboard::DataHelper qw(j je);
use File::Spec;
use File::Temp qw(tempfile);
use bytes ();
use IO::Select;
use IPC::Open3 qw(open3);
use POSIX qw(:sys_wait_h);
use Symbol qw(gensym);
use Time::HiRes ();
use Developer::Dashboard::PageRuntime::StreamHandle;
use Developer::Dashboard::JSON qw(json_encode);
use Developer::Dashboard::PerlEnv ();
use Developer::Dashboard::EnvLoader ();
use Developer::Dashboard::Platform qw(command_argv_for_path command_in_path is_windows);
use Developer::Dashboard::RuntimeManager ();
use Developer::Dashboard::Folder ();
use Template;
use Template::Config;
use Template::Document;
use Developer::Dashboard::Zipper qw(Ajax acmdx zip unzip);

my $SANDPIT_SEQ = 0;

# Injectable POSIX process-group primitive (same pattern as the Platform
# launcher subs) so tests can drive the setpgid failure path without needing a
# session-leader process on the test host.
our $SETPGID = sub { return POSIX::setpgid( 0, 0 ) };

# Saved-Ajax disconnect cleanup timings, in seconds. The grace window is the
# real elapsed time a signalled worker and its owned process group get to run
# their own SIGTERM handlers before the SIGKILL escalation; the poll interval is
# how often that wait re-checks. Both are package variables so tests can drive
# the escalation deterministically without sleeping for a whole window.
our $SAVED_AJAX_TERM_GRACE_SECONDS = 1;
our $SAVED_AJAX_TERM_POLL_SECONDS  = 0.02;

# new(%args)
# Constructs the older-style page runtime used by browser-rendered bookmarks.
# Input: optional path registry and folder alias data.
# Output: Developer::Dashboard::PageRuntime object.
sub new {
    my ( $class, %args ) = @_;
    return bless {
        files   => $args{files},
        paths   => $args{paths},
        aliases => $args{aliases} || {},
    }, $class;
}

# prepare_page(%args)
# Executes older CODE blocks, then applies Template Toolkit rendering.
# Input: page document, source kind, and runtime context hash.
# Output: updated page document object.
sub prepare_page {
    my ( $self, %args ) = @_;
    $self = __PACKAGE__->new if !ref($self);
    my $page   = $args{page} || die 'Missing page';
    my $source = $args{source} || 'saved';
    my $runtime_context = $args{runtime_context} || {};

    my $runtime = $self->run_code_blocks(
        page            => $page,
        source          => $source,
        runtime_context => $runtime_context,
    );

    $page->{meta}{runtime_outputs} = $runtime->{outputs};
    $page->{meta}{runtime_errors}  = $runtime->{errors};
    $self->_render_templates(
        page            => $page,
        runtime_context => $runtime_context,
    );
    return $page;
}

# run_code_blocks(%args)
# Executes CODE sections and returns captured stdout/stderr display chunks.
# Input: page document, source kind, and runtime context hash.
# Output: hash reference with outputs and errors arrays.
sub run_code_blocks {
    my ( $self, %args ) = @_;
    $self = __PACKAGE__->new if !ref($self);
    my $page   = $args{page} || die 'Missing page';
    my $codes  = $page->as_hash->{meta}{codes} || [];
    my $state  = $page->{state} || {};

    return { outputs => [], errors => [] } if ref($codes) ne 'ARRAY' || !@$codes;

    my @outputs;
    my @errors;
    my $sandpit = $self->_new_sandpit(
        state           => $state,
        runtime_context => $args{runtime_context} || {},
    );

    eval {
        CODE:
        for my $block (@$codes) {
            next if ref($block) ne 'HASH';
            my $code = $block->{body} // '';
            next if $code eq '';

            my $result = eval {
                $self->_run_single_block(
                    code            => $code,
                    page            => $page,
                    sandpit         => $sandpit,
                    source          => $args{source} || '',
                    state           => $state,
                    runtime_context => $args{runtime_context} || {},
                );
            };

            if ($@) {
                my $error = "$@";
                if ( $error =~ /^__DD_HIDE__/ ) {
                    next CODE;
                }
                if ( $error =~ /^__DD_STOP__(?:\n(.*))?/s ) {
                    push @errors, $1 if defined $1 && $1 ne '';
                    last CODE;
                }
                push @errors, $error;
                last CODE;
            }

            if ( ref( $result->{merge} ) eq 'HASH' ) {
                $page->merge_state( $result->{merge} );
                $state = $page->{state};
            }

            for my $value ( @{ $result->{returns} } ) {
                if ( ref($value) eq 'HASH' ) {
                    $page->merge_state($value);
                    $state = $page->{state};
                }
                next if ref($value) ne 'HASH' && ref($value) ne 'ARRAY';
                push @outputs, $self->_runtime_value_text($value);
            }

            my $stdout = $result->{stdout};
            my $stderr = $result->{stderr};

            push @outputs, $stdout if $stdout ne '';
            push @errors, $stderr if $stderr ne '';
        }
        1;
    };

    $self->_destroy_sandpit($sandpit);

    return {
        outputs => \@outputs,
        errors  => \@errors,
    };
}

# _runtime_value_text($value)
# Serializes a returned runtime value for in-page output after CODE execution.
# Input: returned Perl scalar reference from a CODE block.
# Output: Perl-ish text string.
sub _runtime_value_text {
    my ( $self, $value ) = @_;
    return '' if !defined $value;
    return '' if ref($value) ne 'HASH' && ref($value) ne 'ARRAY';
    return _runtime_legacy_value($value);
}

# _render_templates(%args)
# Processes bookmark HTML sections through Template Toolkit.
# Input: page document and runtime context hash.
# Output: none; mutates page layout in place.
sub _render_templates {
    my ( $self, %args ) = @_;
    my $page = $args{page} || die 'Missing page';
    my $layout = $page->{layout} || {};
    my $state  = $page->{state}  || {};
    my $template = $layout->{body};
    # The default Template Toolkit opener is "[%". Scalar static HTML cannot
    # execute TT directives or resolve includes, so avoid building request
    # context and a template service when that opener is absent. References
    # remain on the old path so rendering errors stay visible.
    return if !defined $template;
    return if !ref($template) && ( $template eq '' || index( $template, '[%' ) < 0 );

    my $request_context = $page->{meta}{request_context} || {};
    my $current_page = $args{runtime_context}{current_page} || $request_context->{path} || '';
    my %template_runtime = (
        %{ $args{runtime_context} },
        current_page => $current_page,
    );
    my %template_env = (
        %ENV,
        current_page    => $current_page,
        runtime_context => \%template_runtime,
    );

    my $system = $self->_system_context(%args);
    my @tt_roots = $self->_template_include_roots($page);
    my $tt = $self->_template_processor_for_roots(\@tt_roots);
    return if !$tt;

    for my $field (qw(body)) {
        $template = $layout->{$field};
        my $rendered = '';
        my $page_data = $page->as_hash;
        my $template_document = !ref($template)
          ? $self->_template_document_for_source( $tt, \@tt_roots, $template )
          : undef;
        my $template_input = $template_document || \$template;
        my $ok = $tt->process(
            $template_input,
            {
                app    => $page,
                parts  => $page,
                page   => $page_data,
                stash  => $state,
                id     => $page_data->{id},
                title  => $page_data->{title},
                description => $page_data->{description},
                mode   => $page_data->{mode},
                icon   => $page_data->{icon},
                ENV    => \%template_env,
                SYSTEM => $system,
                env    => \%template_env,
                # DD-858: calls a sub as a plain FUNCTION - no implicit
                # invocant is prepended, unlike method() below. Use this for
                # a sub written to take its real arguments starting at
                # position 0; use method() for one written as an instance/
                # class method expecting the invocant first.
                func => sub {
                    my ( $class, $method, @rest ) = @_;
                    return '' if !$class || !$method || !$class->can($method);
                    return UNIVERSAL::can( $class, $method )->(@rest);
                },
                method => sub {
                    my ( $class, $method, @rest ) = @_;
                    return '' if !$class || !$method || !$class->can($method);
                    return $class->$method(@rest);
                },
                eval => sub {
                    my ($code) = @_;
                    my $result = $self->_run_single_block(
                        code            => $code,
                        page            => $page,
                        source          => $args{source} || '',
                        state           => $state,
                        runtime_context => $args{runtime_context},
                    );
                    die $result->{stderr} if $result->{stderr} ne '';
                    return $result->{stdout};
                },
                %$state,
            },
            \$rendered,
        );

        if ($ok) {
            $page->{layout}{$field} = $rendered;
            next;
        }

        $page->{layout}{$field} = '';
        push @{ $page->{meta}{runtime_errors} ||= [] }, '' . $tt->error;
    }
}

# _template_document_for_source($tt, $roots, $source)
# Reuses parsed and compiled TT scalar templates in a bounded worker-local LRU
# while requiring an active request scope, then creates a fresh
# Template::Document per render using cached code references. Exact source and
# ordered include-root keys keep edits and root changes distinct; request-local
# Template services still resolve INCLUDE files afresh.
# Input: configured Template service, ordered include roots, and scalar source.
# Output: fresh Template::Document, or undef to use normal Template processing.
sub _template_document_for_source {
    my ( $self, $tt, $roots, $source ) = @_;
    return if ref($source);
    my $scope = $self->{_template_processor_scope};
    return if ref($scope) ne 'HASH';
    my $source_bytes = bytes::length($source);

    my @roots = ref($roots) eq 'ARRAY' ? @$roots : ('.');
    my $root_key = join "\0", map {
        defined $_ && !ref($_) ? length($_) . ':' . $_ : '0:';
    } @roots;
    my $cache_entry_bytes = $source_bytes + bytes::length($root_key);
    my $cache = $self->{_template_parsed_tree_cache} ||= {
        sources => {},
        entries => 0,
        bytes   => 0,
        clock   => 0,
    };
    my $root_sources = $cache->{sources}{$root_key};
    my $entry = ref($root_sources) eq 'HASH' ? $root_sources->{$source} : undef;
    my $compiled;

    if ($entry) {
        $entry->{used} = ++$cache->{clock};
        $compiled = $entry->{compiled};
    }
    else {
        # Parse and compile before evicting so invalid user templates cannot
        # displace a successful worker-cache entry. One bounded source may be
        # transiently compiled before admission, but retained cache memory stays
        # bounded by source size and entry count.
        return if $source_bytes > 262_144 || $cache_entry_bytes > 262_144;
        my $parser = Template::Config->parser( { EVAL_PERL => 1, INCLUDE_PATH => \@roots } );
        return if !$parser;

        my $tree = $parser->parse(
            $source,
            { name => 'input text', time => time() },
        );
        return if ref($tree) ne 'HASH';
        my %compile_document = %{$tree};
        $compile_document{DEFBLOCKS} = { %{ $tree->{DEFBLOCKS} || {} } };
        $compile_document{METADATA} = {
            name    => 'input text',
            modtime => time(),
            %{ $tree->{METADATA} || {} },
        };
        my $compiled_document = Template::Document->new(\%compile_document);
        return if !$compiled_document;
        $compiled = {
            block    => $compiled_document->block,
            blocks   => $compiled_document->blocks,
            variables => $compiled_document->variables,
            metadata => $tree->{METADATA} || {},
        };

        my $cacheable = 1;
        while ( $cache->{entries} >= 16 || $cache->{bytes} + $cache_entry_bytes > 1_048_576 ) {
            my ( $oldest_root, $oldest_source, $oldest_used );
            for my $candidate_root ( keys %{ $cache->{sources} } ) {
                my $candidate_root_sources = $cache->{sources}{$candidate_root};
                for my $candidate_source ( keys %{$candidate_root_sources} ) {
                    my $candidate = $candidate_root_sources->{$candidate_source};
                    if ( !defined $oldest_used || $candidate->{used} < $oldest_used ) {
                        ( $oldest_root, $oldest_source, $oldest_used ) =
                          ( $candidate_root, $candidate_source, $candidate->{used} );
                    }
                }
            }
            if ( !defined $oldest_used ) {
                $cacheable = 0;
                last;
            }
            my $removed = delete $cache->{sources}{$oldest_root}{$oldest_source};
            delete $cache->{sources}{$oldest_root} if !keys %{ $cache->{sources}{$oldest_root} };
            $cache->{entries}--;
            $cache->{bytes} -= $removed->{bytes};
        }
        if ($cacheable) {
            $cache->{sources}{$root_key}{$source} = {
                compiled => $compiled,
                bytes    => $cache_entry_bytes,
                used     => ++$cache->{clock},
            };
            $cache->{entries}++;
            $cache->{bytes} += $cache_entry_bytes;
        }
    }

    return if ref($compiled) ne 'HASH' || ref($compiled->{block}) ne 'CODE';
    my %document = (
        BLOCK     => $compiled->{block},
        DEFBLOCKS => { %{ $compiled->{blocks} || {} } },
        VARIABLES => $compiled->{variables},
    );
    $document{METADATA} = {
        name    => 'input text',
        modtime => time(),
        %{ $compiled->{metadata} || {} },
    };
    my $compiled_document = Template::Document->new(\%document);
    return if !$compiled_document;
    return $compiled_document;
}

# _template_processor_for_roots($roots)
# Reuses a Template Toolkit service only within an explicit request scope while
# its ordered include roots and root-existence state remain unchanged; outside
# that scope each render receives a fresh service so file edits are visible.
# Input: array reference of allowed include directory paths.
# Output: Template Toolkit service object, or undef when initialization fails.
sub _template_processor_for_roots {
    my ( $self, $roots ) = @_;
    my @roots = ref($roots) eq 'ARRAY'
      ? grep { defined $_ && !ref($_) && length $_ } @$roots
      : ();
    @roots = ('.') if !@roots;
    my $cache_key = join "\0", map {
        length($_) . ':' . $_ . ':' . ( -d $_ ? 1 : 0 );
    } @roots;
    my $scope = $self->{_template_processor_scope};
    my $cache = ref($scope) eq 'HASH' ? ( $scope->{processors} ||= {} ) : {};
    return $cache->{$cache_key} if $cache->{$cache_key};

    my $tt = Template->new(
        {
            EVAL_PERL    => 1,
            INCLUDE_PATH => \@roots,
        }
    );
    # TT3 returns undef when NONE of the INCLUDE_PATH directories exist at
    # construction time (unlike TT2 which deferred the check to process()).
    # Preserve that compatibility path and its fallback to the project root or '.'.
    if (!$tt) {
        @roots = grep { -d } @roots;
        $tt = Template->new(
            { EVAL_PERL => 1, INCLUDE_PATH => \@roots }
        ) if @roots;
        $tt ||= Template->new(
            { EVAL_PERL => 1, INCLUDE_PATH => ['.'] }
        );
        return if !$tt;
    }

    $cache->{$cache_key} = $tt if ref($scope) eq 'HASH';
    return $tt;
}

# _template_include_roots($page)
# Builds the allow-listed Template Toolkit include roots for one bookmark.
# Input: page document, optionally carrying the skill_path metadata stamped by
# SkillDispatcher.
# Output: ordered, de-duplicated directory paths for INCLUDE resolution.
sub _template_include_roots {
    my ( $self, $page ) = @_;
    my @roots;
    my %seen;
    my $add = sub {
        my ($root) = @_;
        return if !defined $root || $root eq '' || $seen{$root}++;
        push @roots, $root;
    };
    if ( $self->{paths} ) {
        my $skill_path = ref($page) && ref( $page->{meta} ) eq 'HASH' ? $page->{meta}{skill_path} : undef;
        $add->( File::Spec->catdir( $skill_path, 'dashboards' ) ) if defined $skill_path && $skill_path ne '';
        $add->($_) for $self->{paths}->dashboards_roots;
        # Runtime roots make the documented skills/<name>/dashboards/... form
        # resolvable without permitting arbitrary filesystem paths.
        if ( $self->{paths}->can('runtime_roots') ) {
            $add->($_) for $self->{paths}->runtime_roots;
        }
    }
    $add->('.') if !@roots;
    return @roots;
}

# _code_inc_roots($page)
# Builds the skill-local Perl library roots exposed to older CODE sections for
# one skill page.
# Input: optional page document carrying skill_layers or skill_path metadata.
# Output: ordered list of existing lib directory paths, page-owning skill first
# followed by inherited skill layers from leaf to home.
sub _code_inc_roots {
    my ( $self, $page ) = @_;
    return () if !ref($page) || ref( $page->{meta} ) ne 'HASH';
    my @layers = ref( $page->{meta}{skill_layers} ) eq 'ARRAY'
      ? @{ $page->{meta}{skill_layers} }
      : ();
    my @roots;
    my %seen;
    my $page_skill_path = $page->{meta}{skill_path};
    if ( defined $page_skill_path && $page_skill_path ne '' ) {
        my $page_lib = File::Spec->catdir( $page_skill_path, 'lib' );
        if ( -d $page_lib ) {
            $seen{$page_lib}++;
            push @roots, $page_lib;
        }
    }
    for my $layer ( reverse @layers ) {
        my $lib = File::Spec->catdir( $layer, 'lib' );
        next if !-d $lib || $seen{$lib}++;
        push @roots, $lib;
    }
    return @roots;
}

# _skill_env_overlay($skill_layers)
# Loads ordered skill env files without changing the web worker's environment.
# Input: array reference of skill roots in environment inheritance order.
# Output: hash reference of environment keys added or overridden by skill files.
sub _skill_env_overlay {
    my ( $self, $skill_layers ) = @_;
    return {} if ref($skill_layers) ne 'ARRAY' || !@$skill_layers;
    my $loaded = Developer::Dashboard::EnvLoader->load_skill_layers_into_hash(
        skill_layers => $skill_layers,
        base_env     => \%ENV,
    );
    return $loaded->{env} || {};
}

# _code_env_overlay($page)
# Loads the ordered skill environment for a d2 page without changing the
# web worker's process environment.
# Input: page document carrying skill_layers or skill_path metadata.
# Output: hash reference of environment keys added or overridden by skill env files.
sub _code_env_overlay {
    my ( $self, $page ) = @_;
    return {} if !ref($page) || ref( $page->{meta} ) ne 'HASH';

    my @layers = ref( $page->{meta}{skill_layers} ) eq 'ARRAY'
      ? @{ $page->{meta}{skill_layers} }
      : ();
    if ( !@layers && defined $page->{meta}{skill_path} && $page->{meta}{skill_path} ne '' ) {
        push @layers, $page->{meta}{skill_path};
    }
    return $self->_skill_env_overlay( \@layers );
}

# _system_context(%args)
# Builds the generic SYSTEM hash exposed to bookmark Template Toolkit rendering.
# Input: runtime context hash.
# Output: hash reference of generic runtime/system values.
sub _system_context {
    my ( $self, %args ) = @_;
    return {
        cwd    => $args{runtime_context}{cwd} || '.',
        source => $args{source} || '',
        params => $args{runtime_context}{params} || {},
    };
}

# _run_single_block(%args)
# Executes one CODE block inside the active older sandpit package.
# Input: Perl code string, mutable stash hash, runtime context hash, and optional sandpit hash.
# Output: hash reference with stdout, stderr, returns, and merged stash.
sub _run_single_block {
    my ( $self, %args ) = @_;

    # DD-597: the executed sandpit code may itself run system()/backticks,
    # which mutates the caller's global $? as a side effect; without this
    # guard that stays set in the caller's process after this sub returns.
    local $?;
    my $code            = $args{code} // '';
    my $state           = $args{state} || {};
    my $runtime         = $args{runtime_context} || {};
    my $sandpit         = $args{sandpit};
    my $destroy_sandpit = !$sandpit ? 1 : 0;

    Developer::Dashboard::Folder->configure(
        paths   => $self->{paths},
        aliases => $self->{aliases},
    );
    $sandpit = $self->_new_sandpit(
        state           => $state,
        runtime_context => $runtime,
    ) if !$sandpit;

    my $package = $sandpit->{package} || die 'Missing sandpit package';
    my $wrapped_code = $self->_code_header($state) . $code;
    my @returns;
    my $skill_env = $self->_code_env_overlay( $args{page} );
    local $Developer::Dashboard::Zipper::AJAX_CONTEXT = {
        allow_transient_urls => (
            defined $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS}
              && $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} =~ /\A(?:1|true|yes|on)\z/i
        ) ? 1 : 0,
        page_id      => $args{page} && ref( $args{page} ) ? ( $args{page}->as_hash->{id} || '' ) : '',
        runtime_root => (
              $args{source}
           && $args{source} eq 'skill'
           && $args{page}
           && ref( $args{page} ) eq 'Developer::Dashboard::PageDocument'
           && ref( $args{page}->as_hash->{meta} ) eq 'HASH'
           && ( $args{page}->as_hash->{meta}{skill_path} || '' ) ne ''
        )
        ? ( $args{page}->as_hash->{meta}{skill_path} )
        : ( $self->{paths} ? $self->{paths}->runtime_root : '' ),
        skill_name => (
              $args{source}
           && $args{source} eq 'skill'
           && $args{page}
           && ref( $args{page} ) eq 'Developer::Dashboard::PageDocument'
           && ref( $args{page}->as_hash->{meta} ) eq 'HASH'
        ) ? ( $args{page}->as_hash->{meta}{skill_name} || '' ) : '',
        paths         => $self->{paths},
        source       => $args{source} || '',
    };
    my ( $stdout, $stderr, $exit_code ) = capture {
        local %ENV = ( %ENV, %{$skill_env} );
        local @INC = ( $self->_code_inc_roots( $args{page} ), @INC );
        @returns = $package->__run_code($wrapped_code);
        return $?;
    };
    my @errors = $package->__errors();
    if (@errors) {
        my $error = join '', @errors;
        $self->_destroy_sandpit($sandpit) if $destroy_sandpit;
        die $error;
    }

    $self->_destroy_sandpit($sandpit) if $destroy_sandpit;

    return {
        stdout  => $stdout,
        stderr  => $stderr,
        returns => \@returns,
        merge   => $state,
    };
}

# stream_code_block(%args)
# Executes one CODE block and streams stdout/stderr chunks through callbacks.
# Input: Perl code string, mutable stash hash, runtime context hash, page/source metadata, and writer callbacks.
# Output: hash reference with streamed return values, merged stash, and trailing error text.
sub stream_code_block {
    my ( $self, %args ) = @_;
    my $code            = $args{code} // '';
    my $state           = $args{state} || {};
    my $runtime         = $args{runtime_context} || {};
    my $sandpit         = $args{sandpit};
    my $destroy_sandpit = !$sandpit ? 1 : 0;
    my $stdout_writer   = $args{stdout_writer} || \&_noop_writer;
    my $stderr_writer   = $args{stderr_writer} || \&_noop_writer;

    Developer::Dashboard::Folder->configure(
        paths   => $self->{paths},
        aliases => $self->{aliases},
    );
    $sandpit = $self->_new_sandpit(
        state           => $state,
        runtime_context => $runtime,
    ) if !$sandpit;

    my $package = $sandpit->{package} || die 'Missing sandpit package';
    my $wrapped_code = $self->_code_header($state) . $code;
    my @returns;
    my $skill_env = $self->_code_env_overlay( $args{page} );
    local $Developer::Dashboard::Zipper::AJAX_CONTEXT = {
        allow_transient_urls => (
            defined $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS}
              && $ENV{DEVELOPER_DASHBOARD_ALLOW_TRANSIENT_URLS} =~ /\A(?:1|true|yes|on)\z/i
        ) ? 1 : 0,
        page_id      => $args{page} && ref( $args{page} ) ? ( $args{page}->as_hash->{id} || '' ) : '',
        runtime_root => $self->{paths} ? $self->{paths}->runtime_root : '',
        paths        => $self->{paths},
        source       => $args{source} || '',
    };

    tie *STDOUT, 'Developer::Dashboard::PageRuntime::StreamHandle', writer => $stdout_writer;
    tie *STDERR, 'Developer::Dashboard::PageRuntime::StreamHandle', writer => $stderr_writer;
    local $| = 1;
    my $old_stderr = select STDERR;
    $| = 1;
    select $old_stderr;
    {
        local %ENV = ( %ENV, %{$skill_env} );
        local @INC = ( $self->_code_inc_roots( $args{page} ), @INC );
        @returns = $package->__run_code($wrapped_code);
    }
    untie *STDOUT;
    untie *STDERR;

    my @errors = $package->__errors();
    my $error = join '', @errors;

    if ( ref( $args{return_writer} ) eq 'CODE' ) {
        for my $value (@returns) {
            next if ref($value) ne 'HASH' && ref($value) ne 'ARRAY';
            $args{return_writer}->( $self->_runtime_value_text($value) );
        }
    }

    $self->_destroy_sandpit($sandpit) if $destroy_sandpit;

    return {
        returns => \@returns,
        merge   => $state,
        error   => $error,
    };
}

# stream_saved_ajax_file(%args)
# Executes one saved Ajax file as a real process and streams stdout/stderr chunks through callbacks.
# Input: saved file path, request params hash, optional singleton name, skill
#       layer roots, page/source metadata, and writer callbacks.
# Output: hash reference with exit_code and process status word.
sub stream_saved_ajax_file {
    my ( $self, %args ) = @_;
    # A QUERY MUST NOT DECIDE ITS CALLER'S EXIT STATUS (DD-593, same shape as
    # DD-585/589/590/591/592). The direct waitpid($pid,0) fallback below reads
    # $? into $status when the worker exits cleanly, but without this guard
    # the raw $? from that reap stays set in the caller's process after this
    # sub returns. `local` restores the caller's $? on return regardless of
    # what runs inside.
    local $?;
    my $path          = $args{path} || die 'Missing saved ajax file path';
    my $params        = $args{params} || {};
    my $stdout_writer = $args{stdout_writer} || \&_noop_writer;
    my $stderr_writer = $args{stderr_writer} || \&_noop_writer;
    my $singleton     = $self->_normalize_saved_ajax_singleton( $params->{singleton} );
    $self->_kill_saved_ajax_singleton($singleton) if $singleton ne '';
    my @command       = $self->_saved_ajax_command( path => $path );
    my %env           = $self->_saved_ajax_env(
        path      => $path,
        page      => $args{page} || '',
        type      => $args{type} || '',
        params    => $params,
        singleton => $singleton,
        skill_layers => $args{skill_layers},
    );
    my @temp_files = grep { defined $_ && $_ ne '' }
      @env{qw(DEVELOPER_DASHBOARD_AJAX_PARAMS_FILE DEVELOPER_DASHBOARD_AJAX_QUERY_STRING_FILE)};

    my $stdout = gensym;
    my $stderr = gensym;
    my $stdin  = gensym;
    my $pid = eval {
        local %ENV = ( %ENV, %env );
        open3( $stdin, $stdout, $stderr, $self->_saved_ajax_launch_command(@command) );
    };
    if ($@) {
        $self->_cleanup_saved_ajax_temp_files(@temp_files);
        die $@;
    }
    close $stdin;
    my $process_group = $self->_own_saved_ajax_process_group($pid);

    my $select = is_windows() ? undef : IO::Select->new( $stdout, $stderr );
    my $stream_error = '';
    my $disconnected = 0;
    my $saved_status;
    my $terminated_status;
    my $terminated_by_streamer = 0;
    eval {
        if (is_windows()) {
            my $result = $self->_stream_saved_ajax_windows(
                pid           => $pid,
                path          => $path,
                stdout        => $stdout,
                stderr        => $stderr,
                stdout_writer => $stdout_writer,
                stderr_writer => $stderr_writer,
            );
            $stream_error = $result->{error} // '';
            $disconnected = $result->{disconnected} ? 1 : 0;
            $saved_status = $result->{saved_status};
            $terminated_status = $result->{terminated_status};
            $terminated_by_streamer = $result->{terminated} ? 1 : 0;
            1;
        }
        else {
            while (1) {
                my @ready = $select->can_read(0.25);
                if ( !@ready ) {
                    last if !$select->count;
                    my ( $child_exited, $status ) = $self->_saved_ajax_child_exited($pid);
                    if ($child_exited) {
                        $saved_status = $status;
                        my $continued = $self->_drain_saved_ajax_post_exit_handles(
                            path          => $path,
                            select        => $select,
                            stdout        => $stdout,
                            stdout_writer => $stdout_writer,
                            stderr_writer => $stderr_writer,
                        );
                        if ( !$continued ) {
                            $disconnected = 1;
                            die "__DD_AJAX_STREAM_DISCONNECTED__\n";
                        }
                        last;
                    }
                    next;
                }
                for my $fh (@ready) {
                    my $continued = $self->_drain_saved_ajax_ready_handle(
                        fh            => $fh,
                        path          => $path,
                        select        => $select,
                        stdout        => $stdout,
                        stdout_writer => $stdout_writer,
                        stderr_writer => $stderr_writer,
                    );
                    if ( !$continued ) {
                        $disconnected = 1;
                        die "__DD_AJAX_STREAM_DISCONNECTED__\n";
                    }
                }
            }
            1;
        }
    } or do {
        $stream_error = $@;
    };

    $self->_close_saved_ajax_streams( $select, $stdout, $stderr );
    my $fatal_error = '';
    if ($disconnected) {
        $self->_terminate_saved_ajax_process( $pid, $process_group, \$terminated_status )
          if !$terminated_by_streamer;
    }
    elsif ( $stream_error ne '' ) {
        $self->_terminate_saved_ajax_process( $pid, $process_group, \$terminated_status )
          if !$terminated_by_streamer;
        $fatal_error = $stream_error if !$self->_looks_like_stream_disconnect_error($stream_error);
    }
    my $status;
    if ( defined $saved_status ) {
        $status = $saved_status;
    }
    elsif ( defined $terminated_status ) {
        $status = $terminated_status;
    }
    else {
        waitpid( $pid, 0 );
        $status = $?;
    }
    $self->_cleanup_saved_ajax_temp_files(@temp_files);
    die $fatal_error if $fatal_error ne '';
    return {
        disconnected => $disconnected ? 1 : 0,
        exit_code => $status >> 8,
        status    => $status,
    };
}

# _saved_ajax_windows_pipe_available($peek, $fh)
# Reports how many bytes are waiting to be read on one Windows saved-Ajax
# pipe, without blocking. On Windows this uses PeekNamedPipe on the pipe's
# real Win32 HANDLE, which comes from Win32API::File::GetOsFHandle: that
# function takes the filehandle GLOB, never the fileno number — passing
# fileno returns undef even for STDOUT itself. On any other platform
# ($peek undef) it uses the builtin select, which works on pipes there; this
# path exists only so tests that mock is_windows can exercise the Windows
# drain on Linux, and it never touches IO::Select.
# Input: imported PeekNamedPipe function object (undef off Windows) and one
#        pipe handle.
# Output: bytes available (0 when none are waiting), or undef when the pipe
#         cannot be peeked at all — including after the child closed it, so
#         EOF is then found by sysread returning 0, exactly as on POSIX.
sub _saved_ajax_windows_pipe_available {
    my ( $self, $peek, $fh ) = @_;
    return undef if !defined $fh || !defined fileno($fh);
    if ( defined $peek ) {
        my $handle = Win32API::File::GetOsFHandle($fh);
        return undef if !defined $handle;
        $^E = 0;
        my $bytes_read  = pack 'L', 0;
        my $total_avail = pack 'L', 0;
        my $bytes_left  = pack 'L', 0;
        my $ok = $peek->Call( $handle, '', 0, $bytes_read, $total_avail, $bytes_left );
        return undef if !$ok;
        return unpack 'L', $total_avail;
    }
    my $fd = fileno($fh);
    return undef if !defined $fd;
    my $rin = '';
    vec( $rin, $fd, 1 ) = 1;
    my $n = select( $rin, undef, undef, 0 );
    return undef if !defined $n;
    return $n ? 1 : 0;
}

# _stream_saved_ajax_windows(%args)
# Streams Windows saved-Ajax pipes in the main thread with a PeekNamedPipe
# readiness loop, mirroring the POSIX IO::Select loop in
# stream_saved_ajax_file. No reader threads: on Windows Perl, creating and
# destroying a pair of reader threads per stream call races at teardown —
# join panics ("PANIC: underlying join failed"), COND_DESTROY (6), hangs,
# and a dying reader's interpreter cleanup closes process-wide handles it
# inherited (STDOUT/STDERR, and any other open handle). PeekNamedPipe on the
# open3 pipes' real Win32 HANDLEs gives the same readiness check select
# gives on POSIX, so the drain needs no threads at all and none of those
# failure modes can occur. The caller handles final file closure and
# preserves the shared result and cleanup contract.
# Input: worker pid, path, stdout/stderr handles, and corresponding writer callbacks.
# Output: hash with disconnected, error, saved status, terminated status, and whether
#         this helper terminated the worker after a disconnect or fatal stream event.
sub _stream_saved_ajax_windows {
    my ( $self, %args ) = @_;
    my $pid           = $args{pid} || die 'Missing saved ajax worker pid';
    my $path          = $args{path} || '';
    my $stdout        = $args{stdout} || die 'Missing saved ajax stdout handle';
    my $stderr        = $args{stderr} || die 'Missing saved ajax stderr handle';
    my $stdout_writer = $args{stdout_writer} || \&_noop_writer;
    my $stderr_writer = $args{stderr_writer} || \&_noop_writer;

    # PeekNamedPipe lives in kernel32; GetOsFHandle in Win32API::File. Both
    # are Windows-only core modules, loaded lazily here and only on a real
    # Windows perl, so this file still compiles and runs on POSIX perls,
    # where this function never runs except under a mocked is_windows in
    # tests — there $peek stays undef and the readiness check falls back to
    # the builtin select (see _saved_ajax_windows_pipe_available).
    my $peek;
    if ( $^O eq 'MSWin32' ) {
        require Win32API::File;
        require Win32::API;
        $peek = Win32::API->new( 'kernel32', 'PeekNamedPipe', 'QPIPPP', 'I' );
        die 'Could not import PeekNamedPipe from kernel32'
          if !defined $peek;
    }

    # IO::Select is used here only as the handle set the shared drain
    # helpers expect, never for can_read: _drain_saved_ajax_ready_handle
    # and _drain_saved_ajax_post_exit_handles retire a handle from it at
    # EOF. can_read is never called, so the Windows select-on-pipes
    # limitation does not apply. Liveness is tracked separately in @live
    # (below), from fileno, so the loop never depends on remove() sticking.
    my $select = IO::Select->new( $stdout, $stderr );

    # Live pipe handles, retired by fileno after the drain closes one.
    # A closed handle can never become ready again; tracking it here means
    # a select object whose remove() does not stick can never leave a
    # closed handle in the loop to spin on.
    my @live = ( $stdout, $stderr );

    my ( $saved_status, $terminated_status, $disconnected, $terminated );
    my $stream_error = '';
    my $fatal_error;
    eval {
        STREAM: while (1) {
            my ( @ready, @broken );
            for my $fh (@live) {
                my $avail = $self->_saved_ajax_windows_pipe_available( $peek, $fh );
                if ( !defined $avail ) {
                    push @broken, $fh;
                }
                elsif ( $avail > 0 ) {
                    push @ready, $fh;
                }
            }
            # Drain broken handles first: a sysread on one surfaces EOF as
            # a clean retire and a read failure as a reported error, exactly
            # as the POSIX loop does for a ready handle.
            for my $fh ( @broken, @ready ) {
                my $continued = eval {
                    $self->_drain_saved_ajax_ready_handle(
                        fh            => $fh,
                        path          => $path,
                        select        => $select,
                        stdout        => $stdout,
                        stdout_writer => $stdout_writer,
                        stderr_writer => $stderr_writer,
                    );
                };
                if ($@) {
                    # A writer exception is a stream error, not a fatal
                    # failure of this helper: report it, terminate the
                    # worker below, and return it in the result hash, as
                    # the threaded reader did before it.
                    $stream_error = $@;
                    last STREAM;
                }
                if ( !$continued ) {
                    $disconnected = 1;
                    last STREAM;
                }
            }
            # Retire handles the drain closed (EOF or read error): a closed
            # handle can never become ready again, and its fileno is undef
            # after close. Tracking liveness from fileno, instead of from
            # $select->count, means a select object whose remove() does
            # not stick can never leave a closed handle in the loop to spin
            # on without ever checking child exit or sleeping.
            @live = grep { defined fileno($_) } @live;
            last STREAM if !@live;
            next STREAM if @broken || @ready;
            my ( $child_exited, $status ) = $self->_saved_ajax_child_exited($pid);
            if ($child_exited) {
                $saved_status = $status if !defined $saved_status;
                my $continued = eval {
                    $self->_drain_saved_ajax_post_exit_handles(
                        path          => $path,
                        select        => $select,
                        stdout        => $stdout,
                        stdout_writer => $stdout_writer,
                        stderr_writer => $stderr_writer,
                    );
                };
                if ($@) {
                    $stream_error = $@;
                    last STREAM;
                }
                $disconnected = 1 if !$continued;
                last STREAM;
            }
            Time::HiRes::sleep(0.05);
        }
        1;
    } or do {
        $fatal_error = $@;
    };
    if ( $disconnected || $stream_error ne '' ) {
        $self->_terminate_saved_ajax_process( $pid, undef, \$terminated_status );
        $terminated = 1;
    }
    if ( defined $fatal_error && !$terminated ) {
        # The stream died mid-flight: terminate the worker so its pipes
        # close instead of leaving a live child behind.
        eval { $self->_terminate_saved_ajax_process( $pid, undef, \$terminated_status ); 1 };
        $terminated = 1;
    }
    die $fatal_error if defined $fatal_error;

    return {
        disconnected      => $disconnected ? 1 : 0,
        error             => $stream_error,
        saved_status      => $saved_status,
        terminated_status => $terminated_status,
        terminated        => $terminated ? 1 : 0,
    };
}

# _saved_ajax_launch_command(@command)
# Builds the argv used to launch one saved-Ajax worker, wrapping POSIX runs in
# the in-module process-group launcher so disconnect cleanup can signal every
# descendant, while Windows keeps its direct argv unchanged.
# Input: non-empty saved-Ajax command argv list.
# Output: launch-ready argv list for open3().
sub _saved_ajax_launch_command {
    my ( $self, @command ) = @_;
    die "Missing saved ajax command\n" if !@command;
    return @command if is_windows();
    return (
        $^X,
        '-MDeveloper::Dashboard::PageRuntime',
        '-e',
        'Developer::Dashboard::PageRuntime->_exec_saved_ajax_command(@ARGV)',
        @command,
    );
}

# _own_saved_ajax_process_group($pid)
# Records the POSIX process-group id established by the saved-Ajax launcher so
# cancellation can address descendants that the worker forks before exit.
# Input: direct saved-Ajax child process id integer.
# Output: positive POSIX process-group id, or zero on Windows.
sub _own_saved_ajax_process_group {
    my ( $self, $pid ) = @_;
    return 0 if is_windows();
    die "Missing saved ajax process id\n" if !$pid;
    return $pid;
}

# _drain_saved_ajax_post_exit_handles(%args)
# Drains any remaining saved-Ajax stdout/stderr chunks after the child has
# already exited so Windows does not lose the final response body when
# IO::Select stops reporting the pipe handles as readable.
# Input: saved file path, select set, stdout fh, and writer callbacks.
# Output: true when all remaining handles were drained, otherwise false when a
# caller-visible writer disconnect stops the stream.
sub _drain_saved_ajax_post_exit_handles {
    my ( $self, %args ) = @_;
    my $select = $args{select} || die 'Missing select set';
    my @handles = $select->can('handles') ? $select->handles : ();
    for my $fh (@handles) {
        while ( defined $fh && defined fileno($fh) ) {
            my $continued = $self->_drain_saved_ajax_ready_handle(%args, fh => $fh);
            return 0 if !$continued;
        }
    }
    return 1;
}

# _saved_ajax_child_exited($pid)
# Detects whether one saved-Ajax worker process has already exited during an
# idle stream poll so Windows pipe EOF quirks do not stall the parent stream
# loop forever after the child is gone.
# Input: child process id integer.
# Output: list of boolean child-exited flag and optional wait status word.
sub _saved_ajax_child_exited {
    my ( $self, $pid ) = @_;
    # A QUERY MUST NOT DECIDE ITS CALLER'S EXIT STATUS (DD-593, same shape as
    # DD-585/589/590/591/592). waitpid(WNOHANG) below reads $? into the
    # returned status word, but without this guard the raw $? from that reap
    # stays set in the caller's process after this sub returns. `local`
    # restores the caller's $? on return regardless of what runs inside.
    local $?;
    return ( 1, 0 ) if !defined $pid || $pid !~ /^\d+$/ || $pid < 1;
    if ( is_windows() ) {
        # process_exited is the non-reaping completion check, and it stays
        # the gate: nothing is collected for a worker whose exit it has not
        # confirmed. The saved ajax worker is an open3 child, so it sits in
        # Perl's own child table, and a waitpid is the collection that
        # releases that table's handle and yields the worker's real wait
        # status - the same collection the POSIX branch below performs.
        # The reap runs only after the confirmation, and non-blocking, so
        # the poll loops around this sub keep their shape. A pid the child
        # table no longer holds (a GoRoutine spawn child, which waitpid
        # cannot reap on Windows) falls through to wait_process, whose
        # registry keeps that process object alive until the wait.
        require Developer::Dashboard::GoRoutine;
        return ( 0, undef )
          if !Developer::Dashboard::GoRoutine::process_exited($pid);
        my $waited = waitpid( $pid, WNOHANG );
        return ( 1, $? ) if $waited == $pid;
        my $code = Developer::Dashboard::GoRoutine::wait_process($pid);
        return ( 1, $code << 8 );
    }
    my $waited = waitpid( $pid, WNOHANG );
    return $waited == $pid ? ( 1, $? ) : ( 0, undef );
}

# _noop_writer(@parts)
# Accepts streamed output chunks when the caller does not need them.
# A stream writer's return value is its "keep streaming" answer: a defined
# false value tells the saved-Ajax streamer the client has gone, and the
# streamer then terminates the worker. The default writer therefore answers
# true. It used to return an empty string, so a caller that left the writers
# defaulted had its worker terminated at the first chunk of output.
# Input: zero or more ignored chunk parts.
# Output: true value.
sub _noop_writer { return 1 }

# _drain_saved_ajax_ready_handle(%args)
# Reads one ready saved-Ajax process pipe handle and forwards the chunk or error to the right writer.
# Input: ready fh, active select set, stdout fh, saved file path, and writer callbacks.
# Output: true value when streaming should continue, otherwise false when the client disconnected.
sub _drain_saved_ajax_ready_handle {
    my ( $self, %args ) = @_;
    my $fh            = $args{fh}            || die 'Missing ready handle';
    my $path          = $args{path}          || '';
    my $select        = $args{select}        || die 'Missing select set';
    my $stdout        = $args{stdout}        || die 'Missing stdout handle';
    my $stdout_writer = $args{stdout_writer} || \&_noop_writer;
    my $stderr_writer = $args{stderr_writer} || \&_noop_writer;
    my $chunk = '';
    my $bytes = $self->_stream_sysread( $fh, \$chunk );
    if ( !defined $bytes ) {
        return 1 if $!{EINTR};
        $stderr_writer->("Unable to read ajax stream for $path: $!\n");
        $select->remove($fh);
        close $fh;
        return 1;
    }
    if ( $bytes == 0 ) {
        $select->remove($fh);
        close $fh;
        return 1;
    }
    my $ready_fileno  = fileno($fh);
    my $stdout_fileno = fileno($stdout);
    if ( defined $stdout_fileno && $ready_fileno == $stdout_fileno ) {
        my $continued = $stdout_writer->($chunk);
        return defined $continued ? $continued : 1;
    }
    my $continued = $stderr_writer->($chunk);
    return defined $continued ? $continued : 1;
}

# _close_saved_ajax_streams($select, @handles)
# Closes the saved-Ajax select set and any remaining pipe handles after streaming stops.
# Input: IO::Select object plus zero or more pipe handles.
# Output: true value.
sub _close_saved_ajax_streams {
    my ( $self, $select, @handles ) = @_;
    if ( $select && eval { $select->can('handles') } ) {
        for my $fh ( $select->handles ) {
            next if !defined fileno($fh);
            $select->remove($fh);
            close $fh;
        }
    }
    for my $fh (@handles) {
        next if !defined $fh;
        next if !defined fileno($fh);
        close $fh;
    }
    return 1;
}

# _terminate_saved_ajax_process($pid, $process_group, $status_ref)
# Stops one saved-Ajax worker and its owned POSIX process group after stream
# cancellation or writer failure, retaining direct-pid behavior on Windows.
# Input: child process id integer, optional positive POSIX process-group id, and
# an optional scalar reference that receives the worker wait status when the
# worker exited inside the grace window.
# Output: true value.
sub _terminate_saved_ajax_process {
    my ( $self, $pid, $process_group, $status_ref ) = @_;
    return 1 if !$pid;
    my $owns_group = !is_windows() && defined $process_group && $process_group =~ /^\d+$/ && $process_group > 0;
    return 1 if !$owns_group && !kill 0, $pid;
    kill 15, -$process_group if $owns_group;
    if ( is_windows() ) {
        # Perl kill TERM never reaches a CreateProcess child (it has no
        # console to deliver the event to), so terminate through the native
        # process API, which maps TERM onto native termination. The
        # escalation below does the same for KILL.
        require Developer::Dashboard::GoRoutine;
        Developer::Dashboard::GoRoutine::terminate_process( $pid, 'TERM' );
    }
    else {
        kill 15, $pid;
    }
    my $drained = $self->_await_saved_ajax_exit( $pid, ( $owns_group ? $process_group : undef ), $status_ref );
    kill 9, -$process_group if $owns_group && !$drained;

    # Only signal the worker again when the window really expired: a drained
    # wait has already reaped it, and a reaped pid can be reissued by the OS.
    if ( !$drained && kill 0, $pid ) {
        if ( is_windows() ) {
            require Developer::Dashboard::GoRoutine;
            Developer::Dashboard::GoRoutine::terminate_process( $pid, 'KILL' );
        }
        else {
            kill 9, $pid;
        }
    }
    return 1;
}

# _await_saved_ajax_exit($pid, $process_group, $status_ref)
# Waits out the SIGTERM grace window after a saved-Ajax worker was signalled,
# reaping the worker the moment it exits so its own TERM handler is never cut
# short and the caller does not block on a second wait. Elapsed wall-clock time
# bounds the wait, so the escalation is deterministic instead of depending on a
# fixed number of poll iterations.
# Input: worker pid, owned POSIX process-group id or undef for direct-pid
# cleanup, and an optional scalar reference that receives the reaped wait status.
# Output: true when the worker and any owned group went away inside the window,
# false when the window expired with something still alive.
sub _await_saved_ajax_exit {
    my ( $self, $pid, $process_group, $status_ref ) = @_;
    my $deadline = Time::HiRes::time() + $SAVED_AJAX_TERM_GRACE_SECONDS;
    my $reaped   = 0;
    while (1) {
        if ( !$reaped ) {
            my ( $exited, $status ) = $self->_saved_ajax_child_exited($pid);
            if ($exited) {
                $reaped = 1;
                ${$status_ref} = $status if ref($status_ref) eq 'SCALAR';
            }
        }

        # A reaped worker can still have live descendants in the group it led,
        # and those descendants are exactly what the grace window exists for.
        my $worker_gone = $reaped || !kill 0, $pid;
        my $group_alive = defined $process_group && kill 0, -$process_group;
        return 1 if $worker_gone && !$group_alive;
        return 0 if Time::HiRes::time() >= $deadline;
        Time::HiRes::sleep($SAVED_AJAX_TERM_POLL_SECONDS);
    }
}

# _looks_like_stream_disconnect_error($error)
# Detects writer failures that mean the browser stream was closed and the worker should just be stopped.
# Input: raw exception text from one writer callback.
# Output: boolean true when the error matches a disconnect or closed-stream condition.
sub _looks_like_stream_disconnect_error {
    my ( $self, $error ) = @_;
    return 1 if !defined $error || $error eq '';
    return 1 if $error =~ /^__DD_AJAX_STREAM_DISCONNECTED__/;
    return $error =~ /(broken pipe|client disconnected|connection reset|stream closed|connection aborted|write failed|closed handle)/i ? 1 : 0;
}

# _stream_sysread($fh, $chunk_ref)
# Reads one chunk from a saved-Ajax process pipe.
# Input: fh and scalar reference that receives the read chunk.
# Output: byte count or undef on read error.
sub _stream_sysread {
    my ( $self, $fh, $chunk_ref ) = @_;
    return sysread( $fh, ${$chunk_ref}, 8192 );
}

# _saved_ajax_command(%args)
# Resolves the process command used to execute one saved Ajax file.
# Input: saved file path.
# Output: command list suitable for open3.
sub _saved_ajax_command {
    my ( $self, %args ) = @_;
    my $path = $args{path} || die 'Missing saved ajax file path';
    return ( $^X, '-MDeveloper::Dashboard::PageRuntime', '-e', 'Developer::Dashboard::PageRuntime->_run_saved_ajax_perl_file(shift @ARGV)', $path ) if $path =~ /\.pl\z/i;
    return command_argv_for_path($path) if $path =~ /\.(?:ps1|cmd|bat|sh|bash)\z/i;
    return ( command_in_path('python3') || command_in_path('python') || 'python3', $path ) if $path =~ /\.py\z/i;
    open my $fh, '<', $path or die "Unable to read saved ajax file $path: $!";
    my $first_line = <$fh>;
    close $fh;
    return command_argv_for_path($path) if defined $first_line && $first_line =~ /^#!/;
    return ( $^X, '-MDeveloper::Dashboard::PageRuntime', '-e', 'Developer::Dashboard::PageRuntime->_run_saved_ajax_perl_file(shift @ARGV)', $path );
}

# _saved_ajax_env(%args)
# Builds the environment variables exposed to one saved Ajax process run.
# Input: saved file path, page id, type, optional singleton name, request params
#       hash, and skill layer roots whose env files apply to this worker.
# Output: hash of environment key/value pairs.
sub _saved_ajax_env {
    my ( $self, %args ) = @_;
    my $params       = ref( $args{params} ) eq 'HASH' ? $args{params} : {};
    my $params_json  = json_encode($params);
    my $query_string = _query_string_from_params($params);
    my %env = (
        DEVELOPER_DASHBOARD_AJAX_FILE      => $args{path} || '',
        DEVELOPER_DASHBOARD_AJAX_PAGE      => $args{page} || '',
        DEVELOPER_DASHBOARD_AJAX_SINGLETON => $self->_normalize_saved_ajax_singleton( $args{singleton} ),
        DEVELOPER_DASHBOARD_AJAX_TYPE      => $args{type} || '',
        DEVELOPER_DASHBOARD_AJAX_PARAMS    => $params_json,
        DEVELOPER_DASHBOARD_RUNTIME_ROOT   => $self->{paths} ? $self->{paths}->state_root : '',
        DEVELOPER_DASHBOARD_RUNTIME_LAYERS => $self->{paths} ? join( "\n", $self->{paths}->runtime_layers ) : '',
        QUERY_STRING                       => $query_string,
        REQUEST_METHOD                     => 'GET',
    );
    if ( length($params_json) > _saved_ajax_inline_env_limit() ) {
        $env{DEVELOPER_DASHBOARD_AJAX_PARAMS_FILE} = _saved_ajax_temp_file(
            prefix  => 'developer-dashboard-ajax-params-',
            suffix  => '.json',
            content => $params_json,
        );
        $env{DEVELOPER_DASHBOARD_AJAX_PARAMS} = '{}';
    }
    if ( length($query_string) > _saved_ajax_inline_env_limit() ) {
        $env{DEVELOPER_DASHBOARD_AJAX_QUERY_STRING_FILE} = _saved_ajax_temp_file(
            prefix  => 'developer-dashboard-ajax-query-',
            suffix  => '.txt',
            content => $query_string,
        );
        $env{QUERY_STRING} = '';
    }
    if ( $self->{paths} ) {
        my %runtime_env = $self->_runtime_local_perl_env;
        @env{ keys %runtime_env } = values %runtime_env;
    }
    my $skill_env = $self->_skill_env_overlay( $args{skill_layers} );
    @env{ keys %{$skill_env} } = values %{$skill_env};
    return %env;
}

# _runtime_local_perl_env()
# Builds the PERL5LIB environment override that exposes runtime-local optional modules to saved Ajax subprocesses.
# Input: none.
# Output: hash containing the merged PERL5LIB value.
sub _runtime_local_perl_env {
    my ($self) = @_;
    my $paths = $self->{paths} || return ();
    return %{ Developer::Dashboard::PerlEnv->dashboard_child_env(
            extra => [ grep { -d $_ } $paths->runtime_local_lib_roots ],
        ) };
}

# _saved_ajax_inline_env_limit()
# Returns the maximum inline saved-Ajax env payload size before the runtime spills data to temp files.
# Input: none.
# Output: integer byte limit.
sub _saved_ajax_inline_env_limit {
    return 131_072;
}

# _saved_ajax_temp_file(%args)
# Writes one saved-Ajax payload into a temp file so large request data does not exceed exec environment limits.
# Input: hash with optional prefix, optional suffix, and raw text content.
# Output: absolute temp file path string.
sub _saved_ajax_temp_file {
    my (%args) = @_;
    my ( $fh, $path ) = tempfile(
        ( $args{prefix} || 'developer-dashboard-ajax-' ) . 'XXXXXX',
        TMPDIR => 1,
        UNLINK => 0,
        SUFFIX => $args{suffix} || '',
    );
    print {$fh} defined $args{content} ? $args{content} : '';
    close $fh or die "Unable to close saved ajax temp file $path: $!";
    return $path;
}

# _cleanup_saved_ajax_temp_files(@paths)
# Removes any saved-Ajax temp files created to carry oversized request payloads between parent and child processes.
# Input: zero or more temp file path strings.
# Output: true value.
sub _cleanup_saved_ajax_temp_files {
    my ( $self, @paths ) = @_;
    for my $path (@paths) {
        next if !defined $path || $path eq '';
        next if !-e $path;
        unlink $path or die "Unable to remove saved ajax temp file $path: $!";
    }
    return 1;
}

# _normalize_saved_ajax_singleton($singleton)
# Validates one saved-Ajax singleton identifier before it is exposed to the process layer.
# Input: optional singleton string.
# Output: normalized singleton string or an empty string.
sub _normalize_saved_ajax_singleton {
    my ( $self, $singleton ) = @_;
    return '' if !defined $singleton || $singleton eq '';
    die "Invalid ajax singleton name\n" if $singleton =~ /[[:cntrl:]]/;
    return $singleton;
}

# _kill_saved_ajax_singleton($singleton)
# Terminates older saved-Ajax Perl workers that share one singleton identifier.
# Input: validated singleton string.
# Output: true value.
sub _kill_saved_ajax_singleton {
    my ( $self, $singleton ) = @_;
    return 1 if !defined $singleton || $singleton eq '';
    my $pattern = '^d2 ajax: ' . $self->_quote_process_pattern_literal($singleton) . '$';
    Developer::Dashboard::RuntimeManager->_pkill_perl($pattern);
    return 1;
}

# _quote_process_pattern_literal($text)
# Escapes one literal string so it is safe for both pkill regex matching and Perl fallback matching.
# Input: untrusted literal string.
# Output: regex-safe literal string.
sub _quote_process_pattern_literal {
    my ( $self, $text ) = @_;
    $text =~ s/([\\.^$|(){}\[\]*+?])/\\$1/g;
    return $text;
}

# _query_string_from_params($params)
# Serializes flat Ajax params back into a URL query string for child process environment use.
# Input: flat hash reference of request params.
# Output: URL-encoded query string.
sub _query_string_from_params {
    my ($params) = @_;
    return '' if ref($params) ne 'HASH' || !%{$params};
    require URI::Escape;
    return join '&',
      map {
          URI::Escape::uri_escape($_) . '=' . URI::Escape::uri_escape( defined $params->{$_} ? $params->{$_} : '' )
      } sort keys %{$params};
}

# _saved_ajax_perl_wrapper()
# Builds the Perl bootstrap source used for saved Ajax files without a shebang.
# The eval filename keeps generated statements separate from this static module.
# Input: none.
# Output: Perl source string beginning with a stable eval source identity.
sub _saved_ajax_perl_wrapper {
    return <<'PERL';
#line 1 "(eval 1)"
use strict;
use warnings;
use Developer::Dashboard::DataHelper qw(j je);
use Developer::Dashboard::JSON qw(json_decode);
use Developer::Dashboard::Zipper qw(Ajax acmdx zip unzip);
my $old_stdout = select STDOUT;
$| = 1;
select STDERR;
$| = 1;
select $old_stdout;

# On Windows, STDOUT and STDERR start in text (:crlf) mode, so every "\n"
# a skill script prints becomes "\r\n" in the streamed response body. The
# response must carry the script's bytes unchanged on every platform, so
# switch both handles to binary mode here, before the script runs.
binmode STDOUT if $^O eq 'MSWin32';
binmode STDERR if $^O eq 'MSWin32';

my $ajax_params_json = $ENV{DEVELOPER_DASHBOARD_AJAX_PARAMS} || '{}';
if ( ( $ENV{DEVELOPER_DASHBOARD_AJAX_PARAMS_FILE} || '' ) ne '' ) {
    open my $params_fh, '<:raw', $ENV{DEVELOPER_DASHBOARD_AJAX_PARAMS_FILE}
      or die "Unable to read $ENV{DEVELOPER_DASHBOARD_AJAX_PARAMS_FILE}: $!";
    local $/;
    $ajax_params_json = <$params_fh>;
    close $params_fh or die "Unable to close $ENV{DEVELOPER_DASHBOARD_AJAX_PARAMS_FILE}: $!";
}
if ( ( $ENV{QUERY_STRING} || '' ) eq '' && ( $ENV{DEVELOPER_DASHBOARD_AJAX_QUERY_STRING_FILE} || '' ) ne '' ) {
    open my $query_fh, '<:raw', $ENV{DEVELOPER_DASHBOARD_AJAX_QUERY_STRING_FILE}
      or die "Unable to read $ENV{DEVELOPER_DASHBOARD_AJAX_QUERY_STRING_FILE}: $!";
    local $/;
    $ENV{QUERY_STRING} = <$query_fh>;
    close $query_fh or die "Unable to close $ENV{DEVELOPER_DASHBOARD_AJAX_QUERY_STRING_FILE}: $!";
}

our $AJAX_STASH = {};
our $AJAX_PARAMS = eval { json_decode($ajax_params_json) };
$AJAX_PARAMS = {} if ref($AJAX_PARAMS) ne 'HASH';
my $singleton = $ENV{DEVELOPER_DASHBOARD_AJAX_SINGLETON} || '';
$0 = "d2 ajax: $singleton" if $singleton ne '';

sub stash {
    my ($input) = @_;
    die "no input" if !defined $input;
    if ( ref($input) eq 'HASH' ) {
        @{$AJAX_STASH}{ keys %{$input} } = values %{$input};
        return $input;
    }
    return $AJAX_STASH->{$input};
}

sub hide {
    my ($input) = @_;
    stash($input) if ref($input) eq 'HASH';
    return "__DD_HIDE__";
}

sub void {
    my ($input) = @_;
    stash($input) if defined $input;
    return;
}

sub stop {
    my ($message) = @_;
    die defined $message ? $message : '';
}

sub params {
    return $AJAX_PARAMS;
}

my $file = shift @ARGV;
open my $fh, '<', $file or die "Unable to read $file: $!";
local $/;
my $code = <$fh>;
close $fh;
eval "{ $code }";
die $@ if $@;
PERL
}

# _exec_saved_ajax_command(@command)
# Runs inside the launcher child: establishes POSIX process-group ownership and
# replaces the launcher with the saved-Ajax worker command, preserving its argv
# without shell parsing.
# Input: non-empty command argv list.
# Output: never returns on success; dies when grouping or exec fails.
sub _exec_saved_ajax_command {
    my ( $class, @command ) = @_;
    die "Missing saved ajax command\n" if !@command;
    defined $SETPGID->()
      or die "Unable to isolate saved ajax process $$: $!\n";
    die "Unable to exec saved ajax command $command[0]: $!\n" if !$class->_exec_command(@command);
}

# _exec_command(@command)
# Replaces this process with the command. Kept as its own sub because Devel::Cover
# records nothing after a failed exec in the same sub, so the failure path in
# _exec_saved_ajax_command can only be reached by stubbing this helper.
# Input: the command and its arguments.
# Output: false when the exec fails; never returns on success.
sub _exec_command {
    my ( $class, @command ) = @_;
    return exec { $command[0] } @command;
}

# _run_saved_ajax_perl_file($path)
# Executes one saved Perl Ajax file through the in-module bootstrap wrapper so
# Windows does not have to carry a multi-line `perl -e` payload through the
# native process command line.
# Input: saved Ajax Perl file path string.
# Output: true value after the wrapped file has been evaluated.
sub _run_saved_ajax_perl_file {
    my ( $class, $path ) = @_;
    die "Missing saved ajax Perl file path\n" if !defined $path || $path eq '';
    my $wrapper = $class->_saved_ajax_perl_wrapper;
    local @ARGV = ($path);
    eval $wrapper;
    die $@ if $@;
    return 1;
}

# _code_header($state)
# Builds the older lexical stash header injected before each CODE block.
# Input: mutable stash hash reference.
# Output: Perl source string.
sub _code_header {
    my ( $self, $state ) = @_;
    $state ||= {};

    my @keys = grep { /^[A-Za-z_][A-Za-z0-9_]*$/ } sort keys %$state;
    my $header = "use Developer::Dashboard::DataHelper qw(j je);\n";
    return $header if !@keys;

    $header .= sprintf 'my (%s) = @{ $stash }{qw(%s)};' . "\n",
      join( ', ', map { '$' . $_ } @keys ),
      join( ' ', @keys );
    $header .= sprintf 'my (%s) = map { \\$stash->{$_} } qw(%s);' . "\n",
      join( ', ', map { '$' . $_ . '_r' } @keys ),
      join( ' ', @keys );
    return $header;
}

# _sandpit_package_source($package)
# Builds the Perl source of one throwaway sandpit package: the CODE-block
# accessors (stash/hide/void/stop/params) plus the internal error/context
# machinery __run_code and __initial_context call. Its eval filename prevents
# generated package statements from being counted as static module statements.
# Input: fully-qualified package name to declare.
# Output: Perl source text ready for eval, with a stable eval source identity.
sub _sandpit_package_source {
    my ($package) = @_;
    return <<"PERL";
#line 1 "(eval 1)"
package $package;
use strict;
use warnings;
use Developer::Dashboard::Zipper qw(Ajax acmdx zip unzip);

our \$stash = {};
our \$runtime = {};
our \@errors = ();

# __add_error(\@messages)
# Records one or more non-empty CODE-block error messages into this sandpit
# package's error list, for __errors to drain afterward.
# Input: candidate error message strings, empty/undef ones are dropped.
# Output: none.
sub __add_error {
    push \@errors, grep { defined \$_ && \$_ ne '' } \@_;
}

# __errors()
# Drains and returns every error recorded since the last drain.
# Input: none.
# Output: list of recorded error message strings; clears the internal list.
sub __errors {
    my \@copy = \@errors;
    \@errors = ();
    return \@copy;
}

# stash(\$input)
# CODE-block-visible accessor: merges a hash into this sandpit's page stash,
# or reads back one key's stashed value.
# Input: a hash reference to merge in, or a scalar key to look up.
# Output: the input hash reference on a merge; the stashed value on a lookup.
sub stash {
    my (\$input) = \@_;
    die "no input" if !defined \$input;
    if (ref(\$input) eq 'HASH') {
        \@{\$stash}{keys %\$input} = values %\$input;
        return \$input;
    }
    return \$stash->{\$input};
}

# hide(\$input)
# CODE-block-visible: stashes a hash like stash() does, then returns the
# sentinel token that tells the page renderer to omit this value from output.
# Input: a hash reference to stash, or undef.
# Output: the "__DD_HIDE__" sentinel string.
sub hide {
    my (\$input) = \@_;
    stash(\$input) if ref(\$input) eq 'HASH';
    return "__DD_HIDE__";
}

# void(\$input)
# CODE-block-visible: stashes a value like stash() does, but returns nothing
# (unlike hide(), which returns a sentinel) - for updates with no display need.
# Input: a value to stash, or undef.
# Output: none.
sub void {
    my (\$input) = \@_;
    stash(\$input) if defined \$input;
    return;
}

# stop(\$message)
# CODE-block-visible: aborts the current CODE block's evaluation early via the
# internal "__DD_STOP__" die sentinel, carrying an optional message.
# Input: optional message string.
# Output: never returns; always dies.
sub stop {
    my (\$message) = \@_;
    die "__DD_STOP__\\n" . (defined \$message ? \$message : '');
}

# params()
# CODE-block-visible accessor for the current request's params hash.
# Input: none.
# Output: hash reference of request params (empty hash if none set).
sub params {
    return \$runtime->{params} || {};
}

# __initial_context(\$class, \$next_stash, \$next_runtime)
# Resets this sandpit package's stash/runtime/errors state to the values
# supplied for the CODE block about to run.
# Input: class name (unused), stash hash reference, runtime context hash
# reference - both default to an empty hash when undef.
# Output: 1.
sub __initial_context {
    my (\$class, \$next_stash, \$next_runtime) = \@_;
    \$stash = \$next_stash || {};
    \$runtime = \$next_runtime || {};
    \@errors = ();
    return 1;
}

# __run_code(\$class, \$code)
# Evaluates one CODE block's source inside this sandpit package, recording
# any thrown error rather than letting it propagate.
# Input: class name (unused), Perl source string to evaluate.
# Output: the block's own return list; empty on an evaluation error, which is
# instead recorded via __add_error.
sub __run_code {
    my (\$class, \$code) = \@_;
    my \@result = eval "{\$code}";
    __add_error(\$@) if \$@;
    return \@result;
}

1;
PERL
}

# _new_sandpit(%args)
# Creates one throwaway package used across CODE blocks for a single page run.
# Input: mutable stash hash reference and runtime context hash.
# Output: hash reference containing the generated package name.
sub _new_sandpit {
    my ( $self, %args ) = @_;
    my $package = sprintf 'Developer::Dashboard::Sandpit::%d::%d::%d', $$, time, ++$SANDPIT_SEQ;
    $package =~ s/[^A-Za-z0-9:]/_/g;

    my $ok = eval _sandpit_package_source($package);
    die "Unable to setup sandpit $@\n" if !$ok;

    $package->__initial_context(
        $args{state} || {},
        $args{runtime_context} || {},
    );

    return { package => $package };
}

# _destroy_sandpit($sandpit)
# Clears the generated sandpit package to avoid runtime symbol leakage across page runs.
# Input: sandpit hash reference created by _new_sandpit.
# Output: none.
sub _destroy_sandpit {
    my ( $self, $sandpit ) = @_;
    return if ref($sandpit) ne 'HASH' || !$sandpit->{package};
    my $stash = $sandpit->{package};
    no strict 'refs';
    %{"${stash}::"} = ();
    return;
}

# _runtime_legacy_value($value)
# Serializes a Perl scalar, array, or hash into a Perl-ish runtime text form.
# Input: scalar, array reference, or hash reference.
# Output: Perl-ish text string.
sub _runtime_legacy_value {
    my ($value) = @_;
    return 'undef' if !defined $value;
    if ( ref($value) eq 'ARRAY' ) {
        return "[\n  " . join( ",\n  ", map { _runtime_legacy_value($_) } @$value ) . "\n]";
    }
    if ( ref($value) eq 'HASH' ) {
        return "{\n  " . join( ",\n  ", map { sprintf "%s => %s", $_, _runtime_legacy_value( $value->{$_} ) } sort keys %$value ) . "\n}";
    }
    return $value =~ /\A-?\d+(?:\.\d+)?\z/ ? $value : "'" . _runtime_legacy_quote($value) . "'";
}

# _runtime_legacy_quote($text)
# Escapes a scalar string for runtime Perl-ish single-quoted output.
# Input: text string.
# Output: escaped string.
sub _runtime_legacy_quote {
    my ($text) = @_;
    $text =~ s/\\/\\\\/g;
    $text =~ s/'/\\'/g;
    return $text;
}

1;

__END__

=head1 NAME

Developer::Dashboard::PageRuntime - older bookmark renderer and CODE executor

=head1 SYNOPSIS

  my $runtime = Developer::Dashboard::PageRuntime->new(paths => $paths);
  $runtime->prepare_page(page => $page, source => 'saved');

=head1 DESCRIPTION

This module applies Template Toolkit rendering to bookmark HTML and executes
older C<CODE*> blocks while capturing STDOUT and STDERR for in-page display.
For skill pages, it loads the ordered skill C<.env> and C<.env.pl> files into
a request-local environment overlay while CODE executes, without changing the
web worker environment. Saved skill Ajax processes receive the same layered
values through their child environment. Skill C<lib/> directories are also
scoped into C<@INC>, with the page-providing skill first.
Each CODE block imports C<j> and C<je> from
C<Developer::Dashboard::DataHelper> automatically, so saved code does not need
to repeat that import. Skill CODE can also read request-local Dancer2 app
variables established by skill hooks by importing the existing app, for
example C<use Dancer2 appname =E<gt> 'DeveloperDashboard'; print var('foo');>.
The matching skill extension must register its hook with the Dancer2 form
C<hook before =E<gt> sub { var foo =E<gt> 'bar' }>; a bare C<before =E<gt>
sub { ... }> expression does not register a hook.
Web requests may share one Template Toolkit service for an identical ordered
include-root list so page and navigation rendering avoid rebuilding service,
context, and plugin objects. Web::App discards the cache when the request ends;
standalone PageRuntime calls without a request scope construct a fresh service,
so later requests observe include-file edits.

=head1 METHODS

=head2 new, prepare_page, run_code_blocks, stream_code_block, stream_saved_ajax_file

Construct the runtime, render bookmark templates, execute in-process CODE
blocks, and stream saved Ajax files as real child processes. Skill page CODE
receives the skill's layered env values and skill libraries for the duration
of its execution only; saved skill Ajax workers receive the layered env values
in their child process. Page and Ajax CODE runs execute within the active
Dancer2 request context, so imported C<var()> can read values set by a skill's
before hook. On POSIX systems
each saved Ajax worker runs inside its own process group, and disconnect or
stream-error cleanup signals that whole group so descendant processes forked by
the worker terminate with it; Windows keeps direct child-process termination.
Cleanup sends SIGTERM first and then waits a bounded, elapsed-time grace window
for the worker and its group to exit on their own, so a worker that installs a
SIGTERM handler can reap its children, remove scratch files, and flush partial
output before the SIGKILL escalation clears whatever is left.

On Windows, a saved Ajax worker's exit is confirmed before it is collected:
the native process check reports whether the worker has exited, and nothing
is collected while it has not. A worker launched as a direct child of the
runtime, the saved Ajax shape, is then collected with a non-blocking waitpid,
which releases the child-table handle and returns the worker's real wait
status, so the exit code the caller sees is the worker's own rather than a
stand-in. A spawned child that does not sit in the child table is collected
through the spawn registry's wait instead.

=head2 _template_include_roots

Builds the safe Template Toolkit C<INCLUDE_PATH> for a bookmark. It includes
the ordinary layered dashboard roots, the active skill's dashboards root, and
the runtime roots so a skill template can explicitly include
C<skills/foo/dashboards/fragment.tt>. Relative includes such as
C<fragment.tt> continue to resolve from the current skill dashboard first.

Input: page document, optionally carrying C<meta.skill_path>.
Output: ordered list of include-root directory paths.

=head2 _saved_ajax_windows_pipe_available, _stream_saved_ajax_windows

C<_saved_ajax_windows_pipe_available> reports how many bytes are waiting on
one Windows saved-Ajax pipe, without blocking: on Windows it uses
C<PeekNamedPipe> on the pipe's real Win32 HANDLE (from
C<Win32API::File::GetOsFHandle>, which takes the filehandle glob, never the
fileno number), and on any other platform it uses the builtin C<select>,
which works on pipes there. C<_stream_saved_ajax_windows> drains the two
pipes in the main thread with that readiness loop, mirroring the POSIX
C<IO::Select> loop, and terminates the worker after a disconnect or fatal
stream event. It creates no threads: reader threads on Windows Perl race at
teardown (join panics, C<COND_DESTROY>, hangs, and a dying reader's cleanup
closing process-wide handles it inherited). A transient C<EINTR> read is
retried; other read errors are reported through the stderr writer.

Use these private methods through C<stream_saved_ajax_file>; direct calls are
appropriate only for the focused platform and error-path tests. The streaming
helper is used by the saved-Ajax runtime on Windows, where C<IO::Select> cannot
reliably signal anonymous pipe readiness.

  my $result = $runtime->stream_saved_ajax_file(
      path => $saved_ajax_path,
      page => $page_id,
      type => 'text',
      params => { page => $page_id, file => $saved_ajax_name, type => 'text' },
  );

The returned result contains the child exit status and a disconnect flag; read
errors are included in the streamed stderr output.

=head2 _template_processor_for_roots

Builds a Template Toolkit service for an ordered include-root list. Undefined,
reference-valued, and empty roots are discarded; an empty resulting list uses
the current directory. The service is reused only when Web::App establishes a
request-local processor scope and the roots plus their existence state are
unchanged. Without that scope, each render creates a fresh service. This
request boundary prevents a long-lived provider cache from hiding include-file
edits on a later request.

Scalar bookmark bodies that are undefined, empty, or contain no default
C<[%> opener return before environment/context assembly, include-root
discovery, or Template Toolkit setup. Since no TT directive or include can
occur without that opener, static HTML is preserved exactly; bodies containing
TT syntax or reference-valued bodies continue through the normal renderer so
existing Template Toolkit behavior and visible failures remain unchanged.

Input: array reference of allowed include-root directory paths.
Output: Template Toolkit service object, or C<undef> if all compatible
initialization attempts fail.

=head2 _template_document_for_source

For scalar template bodies inside an explicit Web::App request scope, reuses
the successful parsed and compiled TT block for the exact body and ordered
include-root set. The retained worker-local LRU admits at most 16 entries, no
source/root key over 256 KiB, and at most 1 MiB of aggregate source/root-key
bytes. It creates a fresh Template::Document for each render, preserving
per-render metadata and avoiding reuse of mutable document state; TT services
remain request-local so changed INCLUDE files are visible on the next request.
Reference-valued bodies, oversized entries, and parser/compiler failures keep
the existing Template Toolkit processing/error path.

Input: Template service, ordered include-root array reference, scalar source.
Output: fresh Template::Document, or C<undef> when normal TT processing should
handle the input.

=for comment FULL-POD-DOC START

=head1 PURPOSE

This module executes and renders dashboard bookmark pages. It evaluates bookmark directives, runs code blocks, exposes browser-side helper functions such as C<fetch_value>, C<stream_value>, and C<stream_data>, and returns the HTML fragments or runtime errors that the web layer displays.

=head1 WHY IT EXISTS

It exists because bookmark execution is the heart of the product. Rendering, code execution, helper injection, and runtime state all need one owner so saved pages, transient pages, and seeded workspaces behave consistently.

=head1 WHEN TO USE

Use this file when changing bookmark rendering, Template Toolkit exposure, code-block execution, automatic DataHelper imports, or Ajax helper generation.

=head1 HOW TO USE

Construct it with the file and path registries plus any path aliases, then feed it a normalized page document. Every CODE block receives the standard C<Developer::Dashboard::DataHelper qw(j je)> import. For skill pages, the exact skill layer that supplied the page is the first scoped C<@INC> entry, followed by the other active skill layers, so module lookup respects the page provider before inherited skill libraries. Let the runtime return render fragments or errors rather than building bookmark execution logic in routes or helper scripts.

=head1 WHAT USES IT

It is used by the web app render/source/edit flows, by skill bookmark rendering, by seeded dashboard pages, and by a large body of page/web regression tests.

=head1 EXAMPLES

Example 1:

  perl -Ilib -MDeveloper::Dashboard::PageRuntime -e 1

Do a direct compile-and-load check against the module from a source checkout.

Example 2:

  prove -lv t/07-core-units.t t/21-refactor-coverage.t

Run the focused regression tests that most directly exercise this module's behavior.

Example 3:

  HARNESS_PERL_SWITCHES=-MDevel::Cover prove -lr t

Recheck the module under the repository coverage gate rather than relying on a load-only probe.

Example 4:

  prove -lr t

Put any module-level change back through the entire repository suite before release.


=for comment FULL-POD-DOC END

=cut
