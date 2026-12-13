package Developer::Dashboard::Config;

use strict;
use warnings;

our $VERSION = '6.58';

use File::Spec;
use File::Path qw(make_path);
use JSON::XS ();
use Developer::Dashboard::JSON qw(json_decode json_encode json_normalize_booleans);

# new(%args)
# Constructs a configuration loader bound to files and paths.
# Input: files and paths objects, plus optional repo_root.
# Output: Developer::Dashboard::Config object.
sub new {
    my ( $class, %args ) = @_;
    my $files = $args{files} || die 'Missing file registry';
    my $paths = $args{paths} || die 'Missing path registry';
    return bless {
        files => $files,
        paths => $paths,
        repo_root => $args{repo_root},
    }, $class;
}

# for_paths($paths)
# Constructs a configuration loader bound to a path registry, building the
# matching file registry itself - the shape both Housekeeper and Doctor
# needed identically (DD-763).
# Input: Developer::Dashboard::PathRegistry object.
# Output: Developer::Dashboard::Config object.
sub for_paths {
    my ( $class, $paths ) = @_;
    require Developer::Dashboard::FileRegistry;
    return $class->new( paths => $paths, files => Developer::Dashboard::FileRegistry->new( paths => $paths ) );
}

# for_path_config($paths)
# Constructs a configuration view for operations that use layered configuration
# and path resolution without creating a file registry. Config reads and writes
# resolve their paths through PathRegistry directly.
# Input: Developer::Dashboard::PathRegistry object.
# Output: Developer::Dashboard::Config object bound to the given path registry.
sub for_path_config {
    my ( $class, $paths ) = @_;
    die 'Missing path registry' if !$paths;
    return bless { paths => $paths }, $class;
}

# load_global(%args)
# Loads the user-global dashboard configuration file.
# Input: optional skill_config_entries array reference already resolved for
# this operation and optional skill_config_entries_out array reference to
# receive the exact entries used during loading.
# Output: configuration hash reference.
sub load_global {
    my ( $self, %args ) = @_;
    die "Unsupported load_global option '$_'\n"
      for grep { $_ ne 'skill_config_entries' && $_ ne 'skill_config_entries_out' } keys %args;
    die "skill_config_entries must be an array reference\n"
      if exists $args{skill_config_entries} && ref( $args{skill_config_entries} ) ne 'ARRAY';
    die "skill_config_entries_out must be an array reference\n"
      if exists $args{skill_config_entries_out} && ref( $args{skill_config_entries_out} ) ne 'ARRAY';

    # A single config load resolves runtime roots through both the global-file
    # and installed-skill readers. Share only the runtime-layer inventory for
    # this operation, preserving any enclosing request scope and ensuring the
    # next load sees filesystem changes made after this one returns.
    my $paths = $self->{paths};
    local $paths->{_runtime_layer_candidate_scope} =
      ref( $paths->{_runtime_layer_candidate_scope} ) eq 'HASH'
      ? $paths->{_runtime_layer_candidate_scope}
      : {};

    my $merged = {};
    my $has_global_config = 0;
    for my $file ( reverse $self->_global_config_files ) {
        next if !-f $file;
        open my $fh, '<:raw', $file or die "Unable to read $file: $!";
        local $/;
        my $config = json_decode(<$fh>);
        if ( !$has_global_config ) {
            $merged = $config;
            $has_global_config = 1;
            next;
        }
        $merged = $self->_merge_hashes( $merged, $config );
    }
    my @skill_config_entries;
    my @fragments = $self->_skill_config_fragments(
        $args{skill_config_entries},
        \@skill_config_entries,
    );
    @{ $args{skill_config_entries_out} } = @skill_config_entries
      if exists $args{skill_config_entries_out};
    for my $fragment (@fragments) {
        $merged = $self->_merge_hashes( $merged, $fragment );
    }
    if ( $has_global_config && !@fragments ) {
        $merged->{collectors} = $self->_merge_named_hash_array( [], $merged->{collectors}, 'name' )
          if ref( $merged->{collectors} ) eq 'ARRAY';
        $merged->{providers} = $self->_merge_named_hash_array( [], $merged->{providers}, 'id' )
          if ref( $merged->{providers} ) eq 'ARRAY';
        $merged->{indicators} = $self->_merge_named_hash_array( [], $merged->{indicators}, 'name' )
          if ref( $merged->{indicators} ) eq 'ARRAY';
    }
    return $merged;
}

# save_global($config)
# Saves the user-global dashboard configuration file.
# Input: configuration hash reference.
# Output: written file path string.
sub save_global {
    my ( $self, $config ) = @_;
    return $self->_write_json_atomic( $self->_global_config_file, json_encode( $config || {} ) );
}

# _write_json_atomic($file, $text)
# Persists JSON text to a config file atomically: it stages the payload in a
# sibling temporary file, hardens the temp file, checks close(), and renames it
# over the target so a concurrent reader never observes a truncated or
# partially written config, and a failed write never destroys the previous file.
# Input: destination config file path string and already-encoded JSON text.
# Output: written destination file path string.
sub _write_json_atomic {
    my ( $self, $file, $text ) = @_;
    my $temp = $file . '.tmp.' . $$ . '.' . int( rand(1_000_000) );
    open my $fh, '>:raw', $temp or die "Unable to write $temp: $!";
    print {$fh} $text;
    close $fh or die "Unable to close $temp: $!";
    $self->{paths}->secure_file_permissions($temp);
    rename $temp, $file or die "Unable to rename $temp to $file: $!";
    $self->{paths}->secure_file_permissions($file);
    return $file;
}

# save_global_defaults($defaults)
# Persists only missing global configuration defaults without overwriting
# existing user settings in config.json.
# Input: defaults hash reference.
# Output: written file path string.
sub save_global_defaults {
    my ( $self, $defaults ) = @_;
    $defaults ||= {};
    my $current = $self->_load_writable_global;
    my $merged = $self->_merge_hashes( $defaults, $current );
    return $self->save_global($merged);
}

# ensure_global_file()
# Ensures the writable config.json exists, seeding '{}' only when the file is
# missing and leaving any existing file untouched.
# Input: none.
# Output: writable configuration file path string.
sub ensure_global_file {
    my ($self) = @_;
    my $file = $self->_global_config_file;
    return $file if -e $file;
    return $self->save_global( {} );
}

# load_repo()
# Loads repo-local configuration from the active project root.
# Input: none.
# Output: configuration hash reference.
sub load_repo {
    my ($self) = @_;
    $self->{repo_root} = $self->{paths}->current_project_root if !$self->{repo_root};
    my $repo = $self->{repo_root} || return {};
    my $file = File::Spec->catfile( $repo, '.developer-dashboard.json' );
    return {} if !-f $file;
    open my $fh, '<:raw', $file or die "Unable to read $file: $!";
    local $/;
    return json_decode(<$fh>);
}

# merged(%args)
# Returns the merged global and repo-local configuration view, skipping a
# redundant merge when the repo layer contributes no keys.
# Input: optional skill_config_entries array reference shared with other
# readers, and optional skill_config_entries_out array reference populated with
# the entries actually read by this operation.
# Output: merged configuration hash reference.
sub merged {
    my ( $self, %args ) = @_;
    die "Unsupported merged option '$_'\n"
      for grep { $_ ne 'skill_config_entries' && $_ ne 'skill_config_entries_out' } keys %args;
    die "skill_config_entries must be an array reference\n"
      if exists $args{skill_config_entries} && ref( $args{skill_config_entries} ) ne 'ARRAY';
    die "skill_config_entries_out must be an array reference\n"
      if exists $args{skill_config_entries_out} && ref( $args{skill_config_entries_out} ) ne 'ARRAY';
    my $global = $self->load_global(%args);
    my $repo   = $self->load_repo;

    return $global if ref($repo) eq 'HASH' && !%{$repo};
    return $self->_merge_hashes( $global, $repo );
}

# _merge_hashes($left, $right)
# Recursively merges configuration hashes so nested config domains can extend each other.
# Input: two hash references where right-hand values override left-hand values.
# Output: merged hash reference.
sub _merge_hashes {
    my ( $self, $left, $right ) = @_;
    $left  ||= {};
    $right ||= {};

    my %merged = (%{$left});
    for my $key ( keys %{$right} ) {
        if ( ref( $left->{$key} ) eq 'HASH' && ref( $right->{$key} ) eq 'HASH' ) {
            $merged{$key} = $self->_merge_hashes( $left->{$key}, $right->{$key} );
            next;
        }
        if ( ref( $left->{$key} ) eq 'ARRAY' && ref( $right->{$key} ) eq 'ARRAY' ) {
            if ( $key eq 'collectors' ) {
                $merged{$key} = $self->_merge_named_hash_array( $left->{$key}, $right->{$key}, 'name' );
                next;
            }
            if ( $key eq 'providers' ) {
                $merged{$key} = $self->_merge_named_hash_array( $left->{$key}, $right->{$key}, 'id' );
                next;
            }
            if ( $key eq 'indicators' ) {
                $merged{$key} = $self->_merge_named_hash_array( $left->{$key}, $right->{$key}, 'name' );
                next;
            }
        }
        $merged{$key} = $right->{$key};
    }

    # Collectors (by name) and providers (by id) are logical sets, so a single
    # contributing layer that already lists the same identity twice must not
    # leak a duplicate into the merged view. Re-collapse them by identity after
    # the merge regardless of how many layers contributed, letting the last
    # duplicate's fields win.
    $merged{collectors} = $self->_merge_named_hash_array( [], $merged{collectors}, 'name' )
      if ref( $merged{collectors} ) eq 'ARRAY';
    $merged{providers} = $self->_merge_named_hash_array( [], $merged{providers}, 'id' )
      if ref( $merged{providers} ) eq 'ARRAY';
    $merged{indicators} = $self->_merge_named_hash_array( [], $merged{indicators}, 'name' )
      if ref( $merged{indicators} ) eq 'ARRAY';

    return \%merged;
}

# _merge_named_hash_array($left, $right, $identity_key)
# Merges configuration arrays of hashes while preserving order and allowing
# deeper layers to override matching logical identities.
# Input: left and right array references plus the identity key string.
# Output: merged array reference.
sub _merge_named_hash_array {
    my ( $self, $left, $right, $identity_key ) = @_;
    my @merged = ();
    my %positions;
    my $has_identity_key = defined $identity_key && $identity_key ne '';

    for my $item ( @{ $left || [] }, @{ $right || [] } ) {
        if ( ref($item) eq 'HASH' && $has_identity_key ) {
            my $identity = $item->{$identity_key};
            if ( defined $identity && $identity ne '' ) {
                my $position = $positions{$identity};
                if ( defined $position ) {
                    $merged[$position] = $self->_merge_named_hash_item( $merged[$position], $item );
                    next;
                }
                $positions{$identity} = scalar @merged;
            }
        }
        push @merged, $item;
    }

    return \@merged;
}

# _merge_named_hash_item($left, $right)
# Merges two logical array members so deeper layers can override individual keys
# without discarding inherited nested hash settings.
# Input: left and right item values from a named array.
# Output: merged item value with right-hand overrides applied.
sub _merge_named_hash_item {
    my ( $self, $left, $right ) = @_;
    return $right if ref($left) ne 'HASH' || ref($right) ne 'HASH';
    return $self->_merge_hashes( $left, $right );
}

# collectors(%args)
# Returns all configured collectors from merged configuration, optionally
# reusing a request snapshot and its already-read skill config entries.
# Input: optional merged_config hash reference paired with its
# skill_config_entries array reference.
# Output: array reference of collector job hash references.
sub collectors {
    my $self = shift;
    my $jobs = $self->_configured_collector_jobs(@_);
    return [ map { $self->_normalize_collector_job($_) } @{$jobs} ];
}

# indicator_collectors(%args)
# Returns only active collector declarations that can contribute indicator
# state, without normalizing execution-only mode, multiplicity, or command fields.
# Input: the same optional merged_config and skill_config_entries snapshot pair
# accepted by collectors().
# Output: array reference of minimal {name, indicator} jobs in collector order.
sub indicator_collectors {
    my $self = shift;
    my $jobs = $self->_configured_indicator_jobs(@_);
    my @indicators;
    for my $job ( @{$jobs} ) {
        next if ref($job) ne 'HASH';
        next if ref( $job->{indicator} ) ne 'HASH';
        next if !defined $job->{name} || $job->{name} eq '';
        next if defined $job->{disable} && $self->_collector_disable_flag( $job->{disable} );
        push @indicators, { name => $job->{name}, indicator => json_normalize_booleans( $job->{indicator} ) };
    }
    return \@indicators;
}

# _configured_collector_jobs(%args)
# Merges built-in, layered, and skill collector declarations while preserving
# identity precedence and the optional checker filter, before caller-specific
# normalization or projection.
# Input: optional merged_config and matching skill_config_entries array reference.
# Output: array reference of merged collector jobs in resolved order.
sub _configured_collector_jobs {
    my ( $self, @options ) = @_;
    my ( $cfg, $skill_config_entries ) = $self->_collector_config_snapshot(@options);
    my @jobs = @{ $self->_builtin_collectors };

    if ( ref( $cfg->{collectors} ) eq 'ARRAY' ) {
        @jobs = @{ $self->_merge_named_hash_array( \@jobs, $cfg->{collectors}, 'name' ) };
    }
    my @skill_jobs = $self->_skill_collectors($skill_config_entries);
    @jobs = @{ $self->_merge_named_hash_array( \@jobs, \@skill_jobs, 'name' ) }
      if @skill_jobs;

    if ( my $filter = $ENV{DEVELOPER_DASHBOARD_CHECKERS} ) {
        my %wanted = map { $_ => 1 } grep { $_ ne '' } split /:/, $filter;
        @jobs = grep { ref($_) eq 'HASH' && $wanted{ $_->{name} } } @jobs;
    }

    return \@jobs;
}

# _configured_indicator_jobs(%args)
# Resolves indicator-bearing built-ins, already-merged configured collectors,
# and skill collectors, avoiding an identity merge when the merged snapshot
# already contains the only declarations and no built-in indicator can collide.
# Input: optional merged_config and matching skill_config_entries array reference.
# Output: array reference of unnormalized collector declarations for status sync.
sub _configured_indicator_jobs {
    my ( $self, @options ) = @_;
    my ( $cfg, $skill_config_entries ) = $self->_collector_config_snapshot(@options);
    my @jobs = grep { ref($_) eq 'HASH' && ref( $_->{indicator} ) eq 'HASH' }
      @{ $self->_builtin_collectors };
    if ( ref( $cfg->{collectors} ) eq 'ARRAY' ) {
        if (@jobs) {
            @jobs = @{ $self->_merge_named_hash_array( \@jobs, $cfg->{collectors}, 'name' ) };
        }
        else {
            @jobs = @{ $cfg->{collectors} };
        }
    }
    my @skill_jobs = $self->_skill_collectors($skill_config_entries);
    @jobs = @{ $self->_merge_named_hash_array( \@jobs, \@skill_jobs, 'name' ) }
      if @skill_jobs;
    if ( my $filter = $ENV{DEVELOPER_DASHBOARD_CHECKERS} ) {
        my %wanted = map { $_ => 1 } grep { $_ ne '' } split /:/, $filter;
        @jobs = grep { ref($_) eq 'HASH' && defined $_->{name} && $wanted{ $_->{name} } } @jobs;
    }
    return \@jobs;
}

# _collector_config_snapshot(%args)
# Validates and resolves the optional merged-config/skill-entry pair shared by
# generic collector execution and indicator-only collector projection.
# Input: optional merged_config hash reference and matching skill_config_entries array reference.
# Output: merged configuration hash reference and the paired skill-entry array reference.
sub _collector_config_snapshot {
    my ( $self, @options ) = @_;
    die "collectors options must be key/value pairs\n" if @options % 2;
    my %args = @options;
    die "Unsupported collectors option '$_'\n"
      for grep { $_ ne 'merged_config' && $_ ne 'skill_config_entries' } keys %args;
    my $has_merged_config = exists $args{merged_config};
    my $has_skill_config_entries = exists $args{skill_config_entries};
    die "merged_config and skill_config_entries must be supplied together\n"
      if ( $has_merged_config && !$has_skill_config_entries )
      || ( !$has_merged_config && $has_skill_config_entries );
    die "merged_config must be a hash reference\n"
      if exists $args{merged_config} && ref( $args{merged_config} ) ne 'HASH';
    die "skill_config_entries must be an array reference\n"
      if exists $args{skill_config_entries} && ref( $args{skill_config_entries} ) ne 'ARRAY';
    my $cfg = $args{merged_config};
    my @skill_config_entries;
    if ( !exists $args{merged_config} ) {
        $cfg = $self->merged( skill_config_entries_out => \@skill_config_entries );
    }
    else {
        @skill_config_entries = @{ $args{skill_config_entries} };
    }
    return ( $cfg, \@skill_config_entries );
}

# _normalize_collector_job($job)
# Applies collector execution defaults and validates bounded multiple-mode
# settings so the runtime sees a stable config contract.
# Input: collector job hash reference.
# Output: normalized collector job hash reference.
sub _normalize_collector_job {
    my ( $self, $job ) = @_;
    return $job if ref($job) ne 'HASH';
    my %normalized = %{$job};
    $normalized{disable} = defined $normalized{disable}
      ? $self->_collector_disable_flag( $normalized{disable} )
      : 0;
    $normalized{mode} = defined $normalized{mode} && $normalized{mode} ne '' ? $normalized{mode} : 'singleton';
    die "Collector '$normalized{name}' has unsupported mode '$normalized{mode}'"
      if $normalized{mode} ne 'singleton' && $normalized{mode} ne 'multiple';
    if ( $normalized{mode} eq 'multiple' ) {
        my $parallel = defined $normalized{multiple} ? $normalized{multiple} : 2;
        die "Collector '$normalized{name}' multiple value must be a positive integer"
          if $parallel !~ /^\d+$/ || $parallel < 1;
        $normalized{multiple} = $parallel + 0;
    }
    else {
        $normalized{multiple} = 1;
    }
    return \%normalized;
}

# _collector_disable_flag($value)
# Normalizes one collector disable value into a stable boolean flag. A JSON
# literal true/false arrives from json_decode as a blessed boolean reference
# (JSON::XS::is_bool detects it), so it is unwrapped to its truth value
# BEFORE the reference test - otherwise "disable": false read as disabled
# (DD-813).
# Input: scalar config value from collector disable.
# Output: numeric boolean where 1 disables the collector and 0 keeps it active.
sub _collector_disable_flag {
    my ( $self, $value ) = @_;
    return 0 if !defined $value;
    $value = $value ? 1 : 0 if JSON::XS::is_bool($value);
    return 1 if ref($value);
    return 0 if $value =~ /\A(?:0|false|no|off)\z/i;
    return $value ne '' ? 1 : 0;
}

# _builtin_collectors()
# Returns the built-in collector job definitions that ship with the runtime.
# Input: none.
# Output: array reference of collector job hash references.
sub _builtin_collectors {
    return [
        {
            name     => 'housekeeper',
            code     => <<'PERL',
my $housekeeper = Developer::Dashboard::Housekeeper->new(
    paths => Developer::Dashboard::PathRegistry->new(
        workspace_roots => [ grep { defined && -d } map { "$ENV{HOME}/$_" } qw(projects src work) ],
        project_roots   => [ grep { defined && -d } map { "$ENV{HOME}/$_" } qw(projects src work) ],
    ),
);
print Developer::Dashboard::JSON::json_encode( $housekeeper->run );
0;
PERL
            cwd      => 'home',
            interval => 900,
        },
    ];
}

# path_aliases()
# Returns configured path aliases from merged configuration, including any
# installed skill's own config/config.json path_aliases block, qualified by
# skill name (DD-977) so cdr/d2 paths can see them at all - a skill's own
# path_aliases were previously invisible outside the skill's own runtime.
# Input: optional nested_skill_entries array reference from a caller sharing
# one runtime inventory; omitted calls discover their own nested entries.
# Output: hash reference of path aliases.
sub path_aliases {
    my $self = shift;
    die "path_aliases options must be key/value pairs\n" if @_ % 2;
    my %args = @_;
    die "Unsupported path_aliases option '$_'\n" for grep { $_ ne 'nested_skill_entries' } keys %args;
    die "nested_skill_entries must be an array reference\n"
      if exists $args{nested_skill_entries} && ref( $args{nested_skill_entries} ) ne 'ARRAY';
    # Skill config fragments contribute only to underscored runtime namespaces,
    # not to path_aliases. Avoid building and merging those unrelated values;
    # the same discovered entries below provide the skill-qualified aliases.
    my $cfg = $self->merged( skill_config_entries => [] );
    my @skill_config_entries = $self->_skill_path_alias_entries;
    my %aliases;
    %aliases = %{ $self->_expand_path_aliases( $cfg->{path_aliases} ) } if ref( $cfg->{path_aliases} ) eq 'HASH';
    my $skill_aliases = $self->_expand_path_aliases(
        $self->_skill_path_aliases( %args, skill_config_entries => \@skill_config_entries )
    );
    @aliases{ keys %{$skill_aliases} } = values %{$skill_aliases};
    return \%aliases;
}

# _skill_path_aliases()
# Returns every installed skill's own path_aliases, each name qualified by its
# skill (DD-977), mirroring _skill_collectors' established
# "prefix unless already prefixed" convention so a skill can pre-qualify its
# own alias names without double-prefixing. A skill's own config already
# merges recursively across every DD-OOP-LAYER it participates in via
# _skill_config_hash (the same _merge_hashes recursion every other nested
# config key gets), so this is layer-merge-safe by construction.
# Input: optional nested_skill_entries and skill_config_entries array
# references passed to their respective readers.
# Output: hash reference of skill-qualified path aliases (unexpanded).
sub _skill_path_aliases {
    my ( $self, %args ) = @_;
    my @skill_config_entries;
    if ( exists $args{skill_config_entries} ) {
        die "skill_config_entries must be an array reference\n"
          if ref( $args{skill_config_entries} ) ne 'ARRAY';
        @skill_config_entries = @{ $args{skill_config_entries} };
    }
    else {
        @skill_config_entries = $self->_skill_config_entries;
    }
    my %aliases;
    for my $entry (@skill_config_entries) {
        die "skill_config_entries must contain hash references\n" if ref($entry) ne 'HASH';
        my $skill_aliases = $entry->{config}{path_aliases};
        next if ref($skill_aliases) ne 'HASH';
        for my $name ( keys %{$skill_aliases} ) {
            next if $name eq '';
            my $qualified_name = $name =~ /^\Q$entry->{skill_name}\E\./
              ? $name
              : $entry->{skill_name} . '.' . $name;
            $aliases{$qualified_name} = $skill_aliases->{$name};
        }
    }
    my $nested = $self->_nested_skill_alias_entries( 'path_aliases', %args );
    @aliases{ keys %{$nested} } = values %{$nested};
    return \%aliases;
}

# _skill_path_alias_entries()
# Reads only each installed skill's layered path_aliases config domain, avoiding
# recursive merging of unrelated skill settings for the path-alias command.
# Input: none; uses the grouped installed-skill layer inventory from PathRegistry.
# Output: ordered skill config-entry hash refs containing skill_name,
# skill_root, and a config hash with path_aliases when present.
sub _skill_path_alias_entries {
    my ($self) = @_;
    my @entries;
    for my $skill ( $self->{paths}->installed_skill_entries ) {
        my $skill_name = $skill->{skill_name};
        my $config = $self->_skill_config_hash(
            $skill_name,
            layers   => $skill->{layers},
            only_key => 'path_aliases',
        );
        next if !%{$config};
        push @entries,
          {
            skill_name => $skill_name,
            skill_root => $skill->{skill_root},
            config     => $config,
          };
    }
    return @entries;
}

# file_aliases()
# Returns configured file aliases from merged configuration, including any
# installed skill's own config/config.json file_aliases block, qualified by
# skill name (DD-978) so cdr/d2 paths can see them at all - a skill's own
# file_aliases were previously invisible outside the skill's own runtime.
# Input: none.
# Output: hash reference of file aliases.
sub file_aliases {
    my ($self) = @_;
    my $cfg = $self->merged;
    my %aliases;
    %aliases = %{ $self->_expand_path_aliases( $cfg->{file_aliases} ) } if ref( $cfg->{file_aliases} ) eq 'HASH';
    my $skill_aliases = $self->_expand_path_aliases( $self->_skill_file_aliases );
    @aliases{ keys %{$skill_aliases} } = values %{$skill_aliases};
    return \%aliases;
}

# _skill_file_aliases()
# Returns every installed skill's own file_aliases, each name qualified by its
# skill (DD-978), mirroring _skill_path_aliases' established
# "prefix unless already prefixed" convention so a skill can pre-qualify its
# own alias names without double-prefixing. A skill's own config already
# merges recursively across every DD-OOP-LAYER it participates in via
# _skill_config_hash (the same _merge_hashes recursion every other nested
# config key gets), so this is layer-merge-safe by construction.
# Input: none.
# Output: hash reference of skill-qualified file aliases (unexpanded).
sub _skill_file_aliases {
    my ($self) = @_;
    my %aliases;
    for my $entry ( $self->_skill_config_entries ) {
        my $skill_aliases = $entry->{config}{file_aliases};
        next if ref($skill_aliases) ne 'HASH';
        for my $name ( keys %{$skill_aliases} ) {
            next if $name eq '';
            my $qualified_name = $name =~ /^\Q$entry->{skill_name}\E\./
              ? $name
              : $entry->{skill_name} . '.' . $name;
            $aliases{$qualified_name} = $skill_aliases->{$name};
        }
    }
    my $nested = $self->_nested_skill_alias_entries('file_aliases');
    @aliases{ keys %{$nested} } = values %{$nested};
    return \%aliases;
}

# _nested_skill_alias_entries($alias_key)
# Shared read-side walker for skill-depth-prefixed path_aliases/file_aliases
# (DD-1004). Owner's rule (Q-182): "add" never writes into a skill's own
# config.json at any depth - so this reads in two priority-ordered passes,
# mirroring the write side exactly. Discovery supplies each entry's resolved
# write location, avoiding a second walk over the same skill layers.
#
# PASS 1 (lower priority) - a nested (depth 2+) skill's own SHIPPED
# defaults, read directly from ITS OWN config.json regardless of .git,
# because that file is a read-only source here, never a write target. Depth
# 1 shipped defaults are deliberately left to the pre-existing
# _skill_config_entries path, which already covers them with full
# DD-OOP-LAYER multi-layer merging that a single-resolved-directory read
# does not attempt to reproduce.
#
# PASS 2 (higher priority, OVERRIDES pass 1 for the same qualified name) -
# whatever save_skill_path_alias/save_skill_file_alias actually wrote,
# resolved with the same location rule as PathRegistry::skill_config_write_location:
# an ancestor skill's config.json,
# or the global config's fallback section when no git-free parent ancestor
# exists (always true at depth 1, since a depth-1 target has no parent
# skill at all - Q-182). This is what lets a user's "d2 path add" override a
# skill-shipped default without ever touching the skill's own file.
# Input: config domain key plus optional nested_skill_entries array reference.
# Output: hash reference of fully-qualified dotted alias names (skill
# segments joined by "." plus the alias name) to their stored (unexpanded)
# path values.
sub _nested_skill_alias_entries {
    my ( $self, $alias_key, %args ) = @_;
    my %aliases;
    my @entries;
    if ( exists $args{nested_skill_entries} ) {
        die "nested_skill_entries must be an array reference\n"
          if ref( $args{nested_skill_entries} ) ne 'ARRAY';
        @entries = @{ $args{nested_skill_entries} };
    }
    else {
        @entries = $self->{paths}->nested_skill_entries(
            include_disabled              => 1,
            include_config_write_location => 1,
        );
    }
    die "nested_skill_entries must contain hash references\n" if grep { ref($_) ne 'HASH' } @entries;

    # PASS 1: nested (depth 2+) shipped defaults, straight from the skill's
    # own file - never routed through the write-location resolver.
    for my $entry (@entries) {
        my $segments = $entry->{segments};
        next if @{$segments} == 1;
        my $config_file = File::Spec->catfile( $entry->{dir}, 'config', 'config.json' );
        next if !-f $config_file;
        my $node = eval { $self->_load_json_hash_file($config_file) };
        next if ref($node) ne 'HASH';
        my $leaf = ref( $node->{$alias_key} ) eq 'HASH' ? $node->{$alias_key} : {};
        for my $name ( keys %{$leaf} ) {
            next if $name eq '';
            $aliases{ join( '.', @{$segments}, $name ) } = $leaf->{$name};
        }
    }

    # PASS 2: user-written ancestor overrides, at every depth including 1 -
    # shadows pass 1 for the same qualified name.
    my $global_fallback_key = 'skills';    # Q-181: owner-confirmed top-level key for the global-config walk-up-exhausted fallback (DD-1004)
    my $global_cfg;
    for my $entry (@entries) {
        my $segments = $entry->{segments};
        my $location = $entry->{config_write_location} or next;

        my $node;
        if ( $location->{kind} eq 'skill' ) {
            my $config_file = File::Spec->catfile( $location->{dir}, 'config', 'config.json' );
            next if !-f $config_file;
            $node = eval { $self->_load_json_hash_file($config_file) };
            next if ref($node) ne 'HASH';
        }
        else {
            $global_cfg = $self->_load_writable_global if !defined $global_cfg;    # loaded once, reused for every later entry needing the global fallback
            $node = ref( $global_cfg->{$global_fallback_key} ) eq 'HASH' ? $global_cfg->{$global_fallback_key} : {};
        }

        for my $seg ( @{ $location->{remaining} } ) {
            $node = ref( $node->{$seg} ) eq 'HASH' ? $node->{$seg} : {};
        }

        my $leaf = ref( $node->{$alias_key} ) eq 'HASH' ? $node->{$alias_key} : {};
        for my $name ( keys %{$leaf} ) {
            next if $name eq '';
            $aliases{ join( '.', @{$segments}, $name ) } = $leaf->{$name};    # overrides pass 1 for the same qualified name
        }
    }

    return \%aliases;
}

# split_skill_alias_name($name)
# Parses a dotted "d2 path/file add" alias name into its skill-depth
# path plus the trailing alias segment (DD-1004), e.g. "foo.bar.something" ->
# (["foo","bar"], "something"). An undotted name is not a skill-prefixed
# alias at all.
# Input: raw alias name string as typed on the command line.
# Output: two-element list of (array reference of skill-name segments,
# trailing alias-name string) when the name contains at least one dot with a
# non-empty segment on both sides; empty list otherwise.
sub split_skill_alias_name {
    my ( $self, $name ) = @_;
    return if !defined $name || index( $name, '.' ) < 0;
    my @parts = split /\./, $name, -1;
    return if grep { $_ eq '' } @parts;    # split() on a plain string never yields an undef element, only possibly-empty ones, so an explicit !defined check here would be dead code
    my $alias = pop @parts;
    return ( \@parts, $alias );
}

# save_skill_path_alias(\@segments, $alias, $path)
# save_skill_file_alias(\@segments, $alias, $path)
# Persists a skill-depth-prefixed path/file alias (DD-1004) at whichever
# location PathRegistry::skill_config_write_location resolves for the given
# segments - NEVER the target skill's own config/config.json (Q-182: the
# owner's rule is unconditional, not only when the target itself carries a
# .git), always its nearest git-free PARENT ancestor, or the global config's
# fallback section when no such parent exists (always true at depth 1) -
# storing it as a NESTED hash mirroring the remaining depth segments, never a
# flattened dotted-string key, so the same structure round-trips through
# _nested_skill_alias_entries regardless of where the walk-up stopped, and
# shadows any shipped default the target skill's own file already declares
# for the same qualified name without ever modifying that file.
# Input: array reference of skill-name segments, trailing alias name string,
# and target path string.
# Output: hash reference containing the fully-qualified dotted alias name and
# its stored (expanded) path.
sub save_skill_path_alias { my ( $self, $segments, $alias, $path, %opts ) = @_; return $self->_save_skill_alias( 'path_aliases', $segments, $alias, $path, %opts ) }
sub save_skill_file_alias { my ( $self, $segments, $alias, $path, %opts ) = @_; return $self->_save_skill_alias( 'file_aliases', $segments, $alias, $path, %opts ) }

# _save_skill_alias($alias_key, \@segments, $alias, $path, %opts)
# Shared implementation behind save_skill_path_alias/save_skill_file_alias.
# Input: config domain key ("path_aliases"/"file_aliases"), array reference
# of skill-name segments, trailing alias name string, target path string,
# and optional %opts ("create"/"mode", DD-1005's lazy-create support - see
# save_global_path_alias for the full contract). The stored leaf value is a
# metadata hash when "create" is given, a bare path string otherwise -
# identical shape to the non-skill-depth storage, so
# _nested_skill_alias_entries's read side needs no change to see it.
# Output: hash reference containing the fully-qualified dotted alias name and
# its stored (expanded) path, plus "create"/"mode" when lazy-create.
sub _save_skill_alias {
    my ( $self, $alias_key, $segments, $alias, $path, %opts ) = @_;
    die 'Missing skill-depth segments' if ref($segments) ne 'ARRAY' || !@{$segments};
    die 'Missing alias name' if !defined $alias || $alias eq '';
    die 'Missing alias target' if !defined $path || $path eq '';

    my $location = $self->{paths}->skill_config_write_location($segments)
      or die "Unable to resolve installed skill path for '" . join( '.', @{$segments} ) . "'\n";
    my $stored_path = $self->_normalize_home_path($path);
    my $mode = defined $opts{mode} && $opts{mode} ne '' ? $opts{mode} : undef;
    my $stored_value = $opts{create}
      ? { path => $stored_path, create => 1, ( defined $mode ? ( mode => $mode ) : () ) }
      : $stored_path;

    if ( $location->{kind} eq 'skill' ) {
        my $config_dir = File::Spec->catdir( $location->{dir}, 'config' );
        make_path($config_dir) if !-d $config_dir;
        my $config_file = File::Spec->catfile( $config_dir, 'config.json' );
        my $cfg = -f $config_file ? $self->_load_json_hash_file($config_file) : {};
        my $target = $cfg;
        for my $seg ( @{ $location->{remaining} } ) {
            $target->{$seg} = {} if ref( $target->{$seg} ) ne 'HASH';
            $target = $target->{$seg};
        }
        $target->{$alias_key} = {} if ref( $target->{$alias_key} ) ne 'HASH';
        $target->{$alias_key}{$alias} = $stored_value;
        $self->_write_json_atomic( $config_file, json_encode($cfg) );
    }
    else {
        my $global_fallback_key = 'skills';    # Q-181: owner-confirmed top-level key for the global-config walk-up-exhausted fallback (DD-1004)
        my $cfg = $self->_load_writable_global;
        $cfg->{$global_fallback_key} = {} if ref( $cfg->{$global_fallback_key} ) ne 'HASH';
        my $target = $cfg->{$global_fallback_key};
        for my $seg ( @{ $location->{remaining} } ) {
            $target->{$seg} = {} if ref( $target->{$seg} ) ne 'HASH';
            $target = $target->{$seg};
        }
        $target->{$alias_key} = {} if ref( $target->{$alias_key} ) ne 'HASH';
        $target->{$alias_key}{$alias} = $stored_value;
        $self->save_global($cfg);
    }

    return {
        name => join( '.', @{$segments}, $alias ),
        path => $self->_expand_config_path($stored_path),
        ( $opts{create} ? ( create => 1, ( defined $mode ? ( mode => $mode ) : () ) ) : () ),
    };
}

# remove_skill_path_alias(\@segments, $alias)
# remove_skill_file_alias(\@segments, $alias)
# Deletes a skill-depth-prefixed path/file alias (DD-1004) from whichever
# location it would have been written to (symmetry with save_skill_*_alias),
# and remains idempotent when the alias was never present there.
# Input: array reference of skill-name segments and trailing alias name
# string.
# Output: hash reference containing the fully-qualified dotted alias name and
# a removal flag.
sub remove_skill_path_alias { my ( $self, $segments, $alias ) = @_; return $self->_remove_skill_alias( 'path_aliases', $segments, $alias ) }
sub remove_skill_file_alias { my ( $self, $segments, $alias ) = @_; return $self->_remove_skill_alias( 'file_aliases', $segments, $alias ) }

# _remove_skill_alias($alias_key, \@segments, $alias)
# Shared implementation behind remove_skill_path_alias/remove_skill_file_alias.
# Input: config domain key, array reference of skill-name segments, and
# trailing alias name string.
# Output: hash reference containing the fully-qualified dotted alias name and
# a removal flag.
sub _remove_skill_alias {
    my ( $self, $alias_key, $segments, $alias ) = @_;
    die 'Missing skill-depth segments' if ref($segments) ne 'ARRAY' || !@{$segments};
    die 'Missing alias name' if !defined $alias || $alias eq '';

    my $qualified_name = join( '.', @{$segments}, $alias );
    my $location = $self->{paths}->skill_config_write_location($segments);
    return { name => $qualified_name, removed => 0 } if !$location;

    my $removed = 0;
    if ( $location->{kind} eq 'skill' ) {
        my $config_file = File::Spec->catfile( $location->{dir}, 'config', 'config.json' );
        return { name => $qualified_name, removed => 0 } if !-f $config_file;
        my $cfg = $self->_load_json_hash_file($config_file);
        my $target = $cfg;
        for my $seg ( @{ $location->{remaining} } ) {
            return { name => $qualified_name, removed => 0 } if ref( $target->{$seg} ) ne 'HASH';
            $target = $target->{$seg};
        }
        if ( ref( $target->{$alias_key} ) eq 'HASH' && exists $target->{$alias_key}{$alias} ) {
            delete $target->{$alias_key}{$alias};
            $removed = 1;
        }
        $self->_write_json_atomic( $config_file, json_encode($cfg) );
    }
    else {
        my $global_fallback_key = 'skills';    # Q-181: owner-confirmed top-level key for the global-config walk-up-exhausted fallback (DD-1004)
        my $cfg = $self->_load_writable_global;
        my $target = ref( $cfg->{$global_fallback_key} ) eq 'HASH' ? $cfg->{$global_fallback_key} : {};
        my $reachable = 1;
        for my $seg ( @{ $location->{remaining} } ) {
            if ( ref( $target->{$seg} ) ne 'HASH' ) {
                $reachable = 0;
                last;
            }
            $target = $target->{$seg};
        }
        # $target is always a hashref here by the same loop invariant as above (it starts as one, and the
        # loop only ever reassigns it to a value already confirmed HASH), so no ref($target) eq 'HASH' check
        # is needed - unlike the loop's own guard, this line is never reached with reachable true and a
        # non-hash $target, so that check would be dead code.
        if ( $reachable && ref( $target->{$alias_key} ) eq 'HASH' && exists $target->{$alias_key}{$alias} ) {
            delete $target->{$alias_key}{$alias};
            $removed = 1;
        }
        $self->save_global($cfg);
    }

    return { name => $qualified_name, removed => $removed };
}

# global_path_aliases()
# Returns only the user-global configured path aliases.
# Input: none.
# Output: hash reference of global path aliases.
sub global_path_aliases {
    my ($self) = @_;
    my $cfg = $self->load_global;
    return {} if ref( $cfg->{path_aliases} ) ne 'HASH';
    return $self->_expand_path_aliases( $cfg->{path_aliases} );
}

# global_file_aliases()
# Returns only the user-global configured file aliases.
# Input: none.
# Output: hash reference of global file aliases.
sub global_file_aliases {
    my ($self) = @_;
    my $cfg = $self->load_global;
    return {} if ref( $cfg->{file_aliases} ) ne 'HASH';
    return $self->_expand_path_aliases( $cfg->{file_aliases} );
}

# watchdog_restart_limit()
# Returns the configured collector-watchdog restart limit, or undef if unset.
# DD-624: makes the tunable discoverable via config.json's "watchdog" section
# (key "restart_limit") rather than only the
# DEVELOPER_DASHBOARD_COLLECTOR_RESTART_LIMIT env var, which RuntimeManager's
# own _collector_restart_limit still checks first and takes precedence over
# this value when both are set.
# Input: none.
# Output: positive integer restart limit, or undef if unset/invalid.
sub watchdog_restart_limit {
    my ($self) = @_;
    my $cfg = $self->merged;
    my $value = $cfg->{watchdog}{restart_limit};
    return undef if !defined $value;
    return undef if $value !~ /^\d+$/;
    return undef if $value < 1;
    return $value + 0;
}

# watchdog_restart_window_seconds()
# Returns the configured collector-watchdog restart-tracking window, or undef
# if unset. See watchdog_restart_limit for the config-key/env-var precedence.
# Input: none.
# Output: positive integer number of seconds, or undef if unset/invalid.
sub watchdog_restart_window_seconds {
    my ($self) = @_;
    my $cfg = $self->merged;
    my $value = $cfg->{watchdog}{restart_window_seconds};
    return undef if !defined $value;
    return undef if $value !~ /^\d+$/;
    return undef if $value < 1;
    return $value + 0;
}

# watchdog_stall_grace_seconds()
# Returns the configured collector-watchdog stall grace period, or undef if
# unset. See watchdog_restart_limit for the config-key/env-var precedence.
# Input: none.
# Output: positive integer number of seconds, or undef if unset/invalid.
sub watchdog_stall_grace_seconds {
    my ($self) = @_;
    my $cfg = $self->merged;
    my $value = $cfg->{watchdog}{stall_grace_seconds};
    return undef if !defined $value;
    return undef if $value !~ /^\d+$/;
    return undef if $value < 1;
    return $value + 0;
}

# web_workers()
# Returns the configured default Starman worker count.
# Input: none.
# Output: positive integer worker count.
sub web_workers {
    my ($self) = @_;
    my $cfg = $self->merged;
    my $workers = $cfg->{web}{workers};
    return 1 if !defined $workers;
    return 1 if $workers !~ /^\d+$/;
    return 1 if $workers < 1;
    return $workers + 0;
}

# ssl_validity_days()
# The lifetime, in days, of a generated self-signed certificate.
# Input: none.
# Output: positive integer; 365 when unset or unusable.
#
# Guards are one per clause rather than one compound condition, matching
# web_workers above. That is not style: a single `||` chain leaves Devel::Cover's
# CONDITION metric with gaps that statement and branch coverage do not reveal, so
# the line reads as covered while one clause has never been observed (DD-624).
#
# The value is deliberately NOT capped. Browsers reject publicly-trusted
# certificates valid beyond 398 days, but that rule covers certificates issued by
# publicly trusted CAs and explicitly not locally-operated ones - so it does not
# reach a self-signed localhost certificate. Clamping here would enforce a rule
# that does not govern this certificate, silently, over a deliberate choice.
#
# That is not the whole story, and a caller warning about large values should say
# both halves. Apple's own guidance confirms the 398-day maximum applies to certs
# from PREINSTALLED roots and not to user- or administrator-added ones. But Safari
# still refuses a long enough certificate even from a user-added root - measured
# externally at roughly 825 days, accepting 398 and 800 and rejecting 1592. So a
# very large value here is honoured by this accessor and may still be rejected by
# the browser, and telling an operator only that the 398 limit does not apply to
# them is true, reassuring, and would leave them puzzled. The 825 figure is
# somebody else's measurement, not a published limit, and is not reproduced here.
# See the HTTPS AND CERTIFICATES section of this module's POD.
sub ssl_validity_days {
    my ($self) = @_;
    my $cfg  = $self->merged;
    return _normalize_ssl_validity_days( $cfg->{web}{ssl_validity_days} );
}

# _normalize_ssl_validity_days($days)
# Validates a configured certificate lifetime without loading configuration,
# allowing web_settings() to normalize from its existing request snapshot.
# Input: configured day count, possibly undefined or invalid.
# Output: positive integer day count, defaulting to 365.
sub _normalize_ssl_validity_days {
    my ($days) = @_;
    return 365 if !defined $days;
    return 365 if $days !~ /^\d+$/;
    return 365 if $days < 1;
    return $days + 0;
}

# ssl_warn_days()
# The number of days before a certificate's expiry at which d2 doctor
# starts warning about it (DD-651). Separate return-undef-style guards rather
# than one compound condition, which is what keeps Devel::Cover's CONDITION
# metric at 100 (DD-624).
# Input: none.
# Output: positive integer number of days.
sub ssl_warn_days {
    my ($self) = @_;
    my $cfg  = $self->merged;
    my $days = $cfg->{web}{ssl_warn_days};
    return 30 if !defined $days;
    return 30 if $days !~ /^\d+$/;
    return 30 if $days < 1;
    return $days + 0;
}

# save_global_web_workers($workers)
# Persists the default Starman worker count in the writable runtime config.
# Input: positive integer worker count.
# Output: hash reference containing the saved worker count.
sub save_global_web_workers {
    my ( $self, $workers ) = @_;
    die 'Missing worker count' if !defined $workers || $workers eq '';
    die 'Worker count must be a positive integer' if $workers !~ /^\d+$/ || $workers < 1;

    my $cfg = $self->_load_writable_global;
    $cfg->{web} = {} if ref( $cfg->{web} ) ne 'HASH';
    $cfg->{web}{workers} = $workers + 0;
    $self->save_global($cfg);

    return {
        workers => $workers + 0,
    };
}

# web_settings(%args)
# Returns the current web service settings (host, port, websocket_port, workers, ssl, no_editor, no_indicators, and optional SSL SAN aliases).
# Loads from global config with sensible defaults if not configured.
# Input: optional merged_config hash reference from the same request snapshot.
# Output: hash reference with host, port, websocket_port, workers, ssl, no_editor, no_indicators, ssl_subject_alt_names, and ssl_validity_days keys.
sub web_settings {
    my $self = shift;
    die "web_settings options must be key/value pairs\n" if @_ % 2;
    my %args = @_;
    die "Unsupported web_settings option '$_'\n" for grep { $_ ne 'merged_config' } keys %args;
    die "merged_config must be a hash reference\n"
      if exists $args{merged_config} && ref( $args{merged_config} ) ne 'HASH';
    my $cfg = exists $args{merged_config} ? $args{merged_config} : $self->merged;
    my $web = $cfg->{web} || {};
    my $ssl_validity_days = _normalize_ssl_validity_days( $web->{ssl_validity_days} );

    return {
        host                  => $web->{host} || '127.0.0.1',
        port                  => defined $web->{port} && $web->{port} =~ /^\d+$/ ? $web->{port} + 0 : 7890,
        websocket_port        => defined $web->{websocket_port} && $web->{websocket_port} =~ /^\d+$/ && $web->{websocket_port} <= 65535 ? $web->{websocket_port} + 0 : 7531,
        workers               => defined $web->{workers} && $web->{workers} =~ /^\d+$/ && $web->{workers} > 0 ? $web->{workers} + 0 : 1,
        ssl                   => $web->{ssl} ? 1 : 0,
        no_editor             => $web->{no_editor} ? 1 : 0,
        no_indicators         => $web->{no_indicators} ? 1 : 0,
        ssl_subject_alt_names => $self->_normalize_ssl_subject_alt_names( $web->{ssl_subject_alt_names} ),
        ssl_validity_days     => $ssl_validity_days + 0,
    };
}

# save_global_web_settings(%args)
# Persists web service settings (host, port, websocket_port, workers, ssl, no_editor, no_indicators, and optional SSL SAN aliases) in the writable runtime config.
# Only saves settings that are explicitly provided, leaving others untouched.
# Input: named arguments (host, port, websocket_port, workers, ssl, no_editor, no_indicators, ssl_subject_alt_names) - any or all can be omitted.
# Output: hash reference containing the saved settings.
sub save_global_web_settings {
    my ( $self, %args ) = @_;
    my $result = {};

    # Validate and prepare each setting
    if ( defined $args{host} ) {
        die 'Host cannot be empty' if $args{host} eq '';
        $result->{host} = $args{host};
    }

    if ( defined $args{port} ) {
        die 'Port must be numeric' if $args{port} !~ /^\d+$/;
        die 'Port must be between 1 and 65535' if $args{port} < 1 || $args{port} > 65535;
        $result->{port} = $args{port} + 0;
    }

    if ( defined $args{websocket_port} ) {
        die 'WebSocket port must be numeric' if $args{websocket_port} !~ /^\d+$/;
        die 'WebSocket port must be between 1 and 65535' if $args{websocket_port} < 1 || $args{websocket_port} > 65535;
        $result->{websocket_port} = $args{websocket_port} + 0;
    }

    if ( defined $args{workers} ) {
        die 'Worker count must be numeric' if $args{workers} !~ /^\d+$/;
        die 'Worker count must be at least 1' if $args{workers} < 1;
        $result->{workers} = $args{workers} + 0;
    }

    if ( defined $args{ssl} ) {
        $result->{ssl} = $args{ssl} ? 1 : 0;
    }

    if ( defined $args{no_editor} ) {
        $result->{no_editor} = $args{no_editor} ? 1 : 0;
    }

    if ( defined $args{no_indicators} ) {
        $result->{no_indicators} = $args{no_indicators} ? 1 : 0;
    }

    if ( exists $args{ssl_subject_alt_names} ) {
        $result->{ssl_subject_alt_names} = $self->_normalize_ssl_subject_alt_names( $args{ssl_subject_alt_names} );
    }

    # Load current config and update with new values
    my $cfg = $self->_load_writable_global;
    $cfg->{web} = {} if ref( $cfg->{web} ) ne 'HASH';

    for my $key ( keys %{$result} ) {
        $cfg->{web}{$key} = $result->{$key};
    }

    $self->save_global($cfg);

    return $result;
}

# _normalize_ssl_subject_alt_names($names)
# Normalizes one configured SSL SAN list into simple trimmed strings.
# Input: array reference of names/IPs or any other value.
# Output: normalized array reference with blank entries removed.
sub _normalize_ssl_subject_alt_names {
    my ( $self, $names ) = @_;
    return [] if ref($names) ne 'ARRAY';
    my @normalized;
    for my $name ( @{$names} ) {
        next if !defined $name;
        next if ref($name);
        $name =~ s/^\s+//;
        $name =~ s/\s+$//;
        next if $name eq '';
        push @normalized, $name;
    }
    return \@normalized;
}

# save_global_path_alias($name, $path, %opts)
# Persists or updates a user-global path alias without disturbing other config domains.
# Input: alias name string, target path string, and optional %opts
# ("create" boolean flag and "mode" octal-string, DD-1005's lazy-create
# support). When "create" is true, the alias is stored as a metadata hash
# ({path=>,create=>1,mode=>}) instead of a bare path string; omitting
# "create" preserves today's plain-string storage exactly (backward
# compatible with every alias written before DD-1005).
# Output: hash reference containing the stored alias mapping, plus "create"
# and "mode" when the alias was marked lazy-create.
sub save_global_path_alias {
    my ( $self, $name, $path, %opts ) = @_;
    die 'Missing path alias name' if !defined $name || $name eq '';
    die 'Missing path alias target' if !defined $path || $path eq '';

    my $cfg = $self->_load_writable_global;
    $cfg->{path_aliases} = {} if ref( $cfg->{path_aliases} ) ne 'HASH';
    my $stored_path = $self->_normalize_home_path($path);
    my $mode = defined $opts{mode} && $opts{mode} ne '' ? $opts{mode} : undef;
    $cfg->{path_aliases}{$name} = $opts{create}
      ? { path => $stored_path, create => 1, ( defined $mode ? ( mode => $mode ) : () ) }
      : $stored_path;
    $self->save_global($cfg);

    return {
        name => $name,
        path => $self->_expand_config_path($stored_path),
        ( $opts{create} ? ( create => 1, ( defined $mode ? ( mode => $mode ) : () ) ) : () ),
    };
}

# remove_global_path_alias($name)
# Deletes a user-global path alias when present and otherwise remains idempotent.
# Input: alias name string.
# Output: hash reference containing alias name and removal flag.
sub remove_global_path_alias {
    my ( $self, $name ) = @_;
    die 'Missing path alias name' if !defined $name || $name eq '';

    my $cfg = $self->_load_writable_global;
    $cfg->{path_aliases} = {} if ref( $cfg->{path_aliases} ) ne 'HASH';
    my $removed = delete $cfg->{path_aliases}{$name} ? 1 : 0;
    $self->save_global($cfg);

    return {
        name    => $name,
        removed => $removed,
    };
}

# save_global_file_alias($name, $path, %opts)
# Persists or updates a user-global file alias without disturbing other config domains.
# Input: alias name string, target file path string, and optional %opts
# ("create" boolean flag and "mode" octal-string, DD-1005's lazy-create
# support) - same contract as save_global_path_alias.
# Output: hash reference containing the stored alias mapping, plus "create"
# and "mode" when the alias was marked lazy-create.
sub save_global_file_alias {
    my ( $self, $name, $path, %opts ) = @_;
    die 'Missing file alias name' if !defined $name || $name eq '';
    die 'Missing file alias target' if !defined $path || $path eq '';

    my $cfg = $self->_load_writable_global;
    $cfg->{file_aliases} = {} if ref( $cfg->{file_aliases} ) ne 'HASH';
    my $stored_path = $self->_normalize_home_path($path);
    my $mode = defined $opts{mode} && $opts{mode} ne '' ? $opts{mode} : undef;
    $cfg->{file_aliases}{$name} = $opts{create}
      ? { path => $stored_path, create => 1, ( defined $mode ? ( mode => $mode ) : () ) }
      : $stored_path;
    $self->save_global($cfg);

    return {
        name => $name,
        path => $self->_expand_config_path($stored_path),
        ( $opts{create} ? ( create => 1, ( defined $mode ? ( mode => $mode ) : () ) ) : () ),
    };
}

# remove_global_file_alias($name)
# Deletes a user-global file alias when present and otherwise remains idempotent.
# Input: alias name string.
# Output: hash reference containing alias name and removal flag.
sub remove_global_file_alias {
    my ( $self, $name ) = @_;
    die 'Missing file alias name' if !defined $name || $name eq '';

    my $cfg = $self->_load_writable_global;
    $cfg->{file_aliases} = {} if ref( $cfg->{file_aliases} ) ne 'HASH';
    my $removed = delete $cfg->{file_aliases}{$name} ? 1 : 0;
    $self->save_global($cfg);

    return {
        name    => $name,
        removed => $removed,
    };
}

# save_path_alias($name, $path)
# save_file_alias($name, $path)
# Top-level "d2 path/file add" entry point (DD-1004): routes a bare
# alias name to the existing global-config behaviour unchanged, and a dotted
# skill-depth-prefixed name (e.g. "foo.bar.something") to
# save_skill_path_alias/save_skill_file_alias instead - the ONE place this
# branch is made, so CLI::Paths and CLI::Files both go through it rather than
# each re-deciding where an alias belongs.
# Input: alias name string as typed on the command line, and target path
# string.
# Output: hash reference containing the stored alias name and path.
sub save_path_alias { my ( $self, $name, $path, %opts ) = @_; return $self->_save_named_alias( 'path', $name, $path, %opts ) }
sub save_file_alias { my ( $self, $name, $path, %opts ) = @_; return $self->_save_named_alias( 'file', $name, $path, %opts ) }

# _save_named_alias($domain, $name, $path, %opts)
# Shared implementation behind save_path_alias/save_file_alias.
# Input: domain string ("path" or "file"), alias name string, target path
# string, and optional %opts ("create"/"mode", DD-1005).
# Output: hash reference containing the stored alias name and path.
sub _save_named_alias {
    my ( $self, $domain, $name, $path, %opts ) = @_;
    my ( $segments, $alias ) = $self->split_skill_alias_name($name);
    return $segments
      ? ( $domain eq 'file' ? $self->save_skill_file_alias( $segments, $alias, $path, %opts ) : $self->save_skill_path_alias( $segments, $alias, $path, %opts ) )
      : ( $domain eq 'file' ? $self->save_global_file_alias( $name, $path, %opts ) : $self->save_global_path_alias( $name, $path, %opts ) );
}

# remove_path_alias($name)
# remove_file_alias($name)
# Top-level "d2 path/file del|rm" entry point (DD-1004): the removal
# symmetry counterpart to save_path_alias/save_file_alias, using the exact
# same dotted-name routing decision.
# Input: alias name string as typed on the command line.
# Output: hash reference containing the alias name and a removal flag.
sub remove_path_alias { my ( $self, $name ) = @_; return $self->_remove_named_alias( 'path', $name ) }
sub remove_file_alias { my ( $self, $name ) = @_; return $self->_remove_named_alias( 'file', $name ) }

# _remove_named_alias($domain, $name)
# Shared implementation behind remove_path_alias/remove_file_alias.
# Input: domain string ("path" or "file"), alias name string.
# Output: hash reference containing the alias name and a removal flag.
sub _remove_named_alias {
    my ( $self, $domain, $name ) = @_;
    my ( $segments, $alias ) = $self->split_skill_alias_name($name);
    return $segments
      ? ( $domain eq 'file' ? $self->remove_skill_file_alias( $segments, $alias ) : $self->remove_skill_path_alias( $segments, $alias ) )
      : ( $domain eq 'file' ? $self->remove_global_file_alias($name) : $self->remove_global_path_alias($name) );
}

# _normalize_home_path($path)
# Rewrites home-relative absolute paths into portable $HOME-prefixed config values.
# Input: path string that may live under the current home directory.
# Output: path string suitable for config persistence.
sub _normalize_home_path {
    my ( $self, $path ) = @_;
    return $path if !defined $path || $path eq '';

    my $home = $self->{paths}->home;
    return $path if !defined $home || $home eq '';
    return '$HOME' if $path eq $home;

    # The portable prefix uses a forward slash, but on Windows both the
    # home and the path use backslashes, so the prefix never matches unless
    # both are folded to one separator first. The fold is Windows-only: on
    # Unix a backslash can be a legitimate filename character.
    my $flat_home = $home;
    my $flat_path = $path;
    if ( $^O eq 'MSWin32' ) {
        $flat_home =~ s{\\}{/}g;
        $flat_path =~ s{\\}{/}g;
    }
    my $home_prefix = $flat_home . '/';
    return '$HOME/' . substr( $flat_path, length($home_prefix) ) if index( $flat_path, $home_prefix ) == 0;

    return $path;
}

# _expand_config_path($path)
# Expands stored $HOME-style config paths back into concrete local filesystem paths.
# Input: stored path string that may start with $HOME or ~.
# Output: expanded path string for runtime use.
sub _expand_config_path {
    my ( $self, $path ) = @_;
    return $path if !defined $path || $path eq '';

    my $home = $self->{paths}->home;
    return $home if defined $home && $path eq '$HOME';
    return File::Spec->canonpath( $home . substr( $path, 5 ) ) if defined $home && $path =~ /^\$HOME(?=\/)/;
    return File::Spec->canonpath( $home . substr( $path, 1 ) ) if defined $home && $path =~ /^~/;

    return $path;
}

# _expand_path_aliases($aliases)
# Expands stored path-alias targets into runtime-ready absolute paths.
# Input: hash reference of alias-to-path mappings, where each value is
# either a bare path string (the pre-DD-1005 shape) or a DD-1005 lazy-create
# metadata hash ({path=>,create=>1,mode=>}).
# Output: hash reference with expanded values - a bare path string stays a
# bare path string, and a metadata hash stays a metadata hash with its
# "path" field expanded, so PathRegistry/FileRegistry's resolver can see the
# create/mode metadata without every OTHER caller of this method (which
# expects a plain string) needing to change.
sub _expand_path_aliases {
    my ( $self, $aliases ) = @_;
    my %expanded;
    for my $name ( keys %{ $aliases || {} } ) {
        my $value = $aliases->{$name};
        $expanded{$name} =
          ref($value) eq 'HASH'
          ? { %{$value}, path => $self->_expand_config_path( $value->{path} ) }
          : $self->_expand_config_path($value);
    }
    return \%expanded;
}

# docker_config()
# Returns docker compose configuration from merged configuration.
# Input: none.
# Output: docker configuration hash reference.
sub docker_config {
    my ($self) = @_;
    my $cfg = $self->merged;
    return {} if ref( $cfg->{docker} ) ne 'HASH';
    return { %{ $cfg->{docker} } };
}

# api_keys()
# Returns layered API-key ajax authorization config from config/api.json files.
# Input: none.
# Output: hash reference keyed by API client name with secret and ajax route list.
sub api_keys {
    my ($self) = @_;
    return $self->api_registry;
}

# api_registry()
# Returns the visible layered API-key ajax authorization config from
# config/api.json files, excluding child-layer tombstones.
# Input: none.
# Output: hash reference keyed by API client name with secret and ajax route list.
#
# DD-874: skill fragments are merged FIRST, as the lowest-priority defaults,
# with every project layer merged on top - never the other way round. Unlike
# _skill_config_fragments (which namespaces each skill's payload under
# {_skillname => ...} and so can never collide with a project key at all),
# _skill_api_fragments returns the raw, un-namespaced key hash: an installed
# skill naming the same API-client key as the operator's own deepest-layer
# config/api.json (set via `d2 api add`) must never be able to silently
# replace its secret/routes or tombstone it. Putting skill fragments first
# just extends this file's own later-merged-wins idiom by one more rung below
# the project layers, rather than inventing new collision-rejection logic.
sub api_registry {
    my ($self) = @_;
    # Skill API fragments and layered api.json files resolve the same runtime
    # inventory several times. Keep the candidate roots stable for this read,
    # without retaining them after the call or replacing an enclosing request
    # scope.
    my $paths = $self->{paths};
    local $paths->{_runtime_layer_candidate_scope} =
      ref( $paths->{_runtime_layer_candidate_scope} ) eq 'HASH'
      ? $paths->{_runtime_layer_candidate_scope}
      : {};

    my $merged = {};
    for my $fragment ( $self->_skill_api_fragments ) {
        $merged = $self->_merge_api_key_hashes( $merged, $fragment );
    }
    for my $file ( reverse $self->_global_api_files ) {
        next if !-f $file;
        $merged = $self->_merge_api_key_hashes( $merged, $self->_load_json_hash_file($file) );
    }
    return $self->_normalize_api_keys($merged);
}

# writable_api_registry()
# Loads only the writable runtime layer config/api.json payload without
# merging inherited parent layers.
# Input: none.
# Output: normalized writable-layer API config hash reference.
sub writable_api_registry {
    my ($self) = @_;
    return $self->_normalize_api_keys(
        $self->_load_writable_api_registry,
        preserve_disabled => 1,
    );
}

# save_writable_api_registry($registry)
# Persists the writable runtime-layer config/api.json payload.
# Input: API config hash reference keyed by API client name.
# Output: written config file path string.
sub save_writable_api_registry {
    my ( $self, $registry ) = @_;
    my $file = $self->_global_api_file;
    $self->{paths}->ensure_dir( $self->{paths}->config_root );
    return $self->_write_json_atomic(
        $file,
        json_encode(
            $self->_normalize_api_keys(
                $registry || {},
                preserve_disabled => 1,
            )
        ),
    );
}

# providers()
# Returns configured provider page definitions.
# Input: none.
# Output: array reference of provider hashes.
sub providers {
    my ($self) = @_;
    my $cfg = $self->merged;
    my @providers = ();
    push @providers, @{ $cfg->{providers} } if ref( $cfg->{providers} ) eq 'ARRAY';
    return \@providers;
}

# _global_config_file()
# Returns the writable global configuration file path for the effective runtime root.
# Input: none.
# Output: writable configuration file path string.
sub _global_config_file {
    my ($self) = @_;
    return File::Spec->catfile( $self->{paths}->config_root, 'config.json' );
}

# _global_api_file()
# Returns the writable runtime-layer config/api.json path.
# Input: none.
# Output: writable API config file path string.
sub _global_api_file {
    my ($self) = @_;
    return File::Spec->catfile( $self->{paths}->config_root, 'api.json' );
}

# _global_config_files()
# Returns the global configuration file candidates in effective lookup order.
# Input: none.
# Output: ordered list of configuration file path strings.
sub _global_config_files {
    my ($self) = @_;
    return map { File::Spec->catfile( $_, 'config.json' ) } $self->{paths}->config_roots;
}

# _global_api_files()
# Returns the layered config/api.json candidates in effective lookup order.
# Input: none.
# Output: ordered list of configuration file path strings.
sub _global_api_files {
    my ($self) = @_;
    return map { File::Spec->catfile( $_, 'api.json' ) } $self->{paths}->config_roots;
}

# _load_writable_global()
# Loads only the writable runtime layer configuration file without merging
# inherited parent-layer settings into the returned hash.
# Input: none.
# Output: configuration hash reference for the writable layer only.
sub _load_writable_global {
    my ($self) = @_;
    my $file = $self->_global_config_file;
    return {} if !-f $file;
    open my $fh, '<:raw', $file or die "Unable to read $file: $!";
    local $/;
    return json_decode(<$fh>);
}

# _load_writable_api_registry()
# Loads only the writable runtime-layer config/api.json payload.
# Input: none.
# Output: decoded API config hash reference for the writable layer only.
sub _load_writable_api_registry {
    my ($self) = @_;
    my $file = $self->_global_api_file;
    return {} if !-f $file;
    return $self->_load_json_hash_file($file);
}

# _load_json_hash_file($file)
# Reads one JSON config file and requires it to decode to a hash reference.
# Input: readable filesystem path string.
# Output: decoded hash reference.
sub _load_json_hash_file {
    my ( $self, $file ) = @_;
    open my $fh, '<:raw', $file or die "Unable to read $file: $!";
    local $/;
    my $decoded = json_decode(<$fh>);
    die "Expected JSON object in $file\n" if ref($decoded) ne 'HASH';
    return $decoded;
}

# _skill_config_fragments($entries, $entries_out)
# Loads installed skill config/config.json payloads as underscored runtime config fragments.
# Input: optional precomputed skill config-entry array reference and optional
# output array reference populated with the entries used.
# Output: ordered list of hash refs such as { _skill_name => { ... } }.
sub _skill_config_fragments {
    my ( $self, $entries, $entries_out ) = @_;
    die "skill config entries must be an array reference\n"
      if defined $entries && ref($entries) ne 'ARRAY';
    die "skill config entries output must be an array reference\n"
      if defined $entries_out && ref($entries_out) ne 'ARRAY';
    my @fragments;
    my @skill_entries = defined $entries ? @{$entries} : $self->_skill_config_entries;
    die "skill config entries must contain hash references\n" if grep { ref($_) ne 'HASH' } @skill_entries;
    @{$entries_out} = @skill_entries if defined $entries_out;
    for my $entry (@skill_entries) {
        push @fragments, { '_' . $entry->{skill_name} => $entry->{config} };
    }
    return @fragments;
}

# _skill_config_entries()
# Enumerates installed skill config payloads together with the skill name and installed root.
# Nested skills (a skill inside another skill's own skills tree) are
# enumerated through the path registry's nested walk and join under
# their dotted segment name, so their config payloads take part in the
# merged fragments and the collector fleet exactly as root-level
# skills' do; a nested skill is not layered across roots, so its single
# discovered directory is its only layer.
# Input: none.
# Output: ordered list of hash refs with skill_name, skill_root, and config.
sub _skill_config_entries {
    my ($self) = @_;
    my @entries;
    my %seen;
    for my $skill ( $self->{paths}->installed_skill_entries ) {
        my $skill_name = $skill->{skill_name};
        my $config = $self->_skill_config_hash( $skill_name, layers => $skill->{layers} );
        next if !%{$config};
        $seen{$skill_name} = 1;
        push @entries,
          {
            skill_name => $skill_name,
            skill_root => $skill->{skill_root},
            config     => $config,
          };
    }
    for my $nested ( $self->{paths}->nested_skill_entries ) {
        next if @{ $nested->{segments} } < 2;
        my $skill_name = join '.', @{ $nested->{segments} };
        next if $seen{$skill_name};
        my $config = $self->_skill_config_hash( $skill_name, layers => [ $nested->{dir} ] );
        next if !%{$config};
        $seen{$skill_name} = 1;
        push @entries,
          {
            skill_name => $skill_name,
            skill_root => $nested->{dir},
            config     => $config,
          };
    }
    return @entries;
}

# _skill_api_fragments()
# Loads installed skill config/api.json payloads as layered API auth fragments.
# Input: none.
# Output: ordered list of api-key hash refs.
sub _skill_api_fragments {
    my ($self) = @_;
    my @fragments;
    for my $entry ( $self->_skill_api_entries ) {
        push @fragments, $entry->{api};
    }
    return @fragments;
}

# _skill_api_entries()
# Enumerates installed skill API auth payloads together with their skill names.
# Input: none.
# Output: ordered list of hash refs with skill_name, skill_root, and api.
sub _skill_api_entries {
    my ($self) = @_;
    my @entries;
    for my $skill ( $self->{paths}->installed_skill_entries ) {
        my $skill_name = $skill->{skill_name};
        my $api = $self->_skill_api_hash( $skill_name, layers => $skill->{layers} );
        next if !%{$api};
        push @entries,
          {
            skill_name => $skill_name,
            skill_root => $skill->{skill_root},
            api        => $api,
          };
    }
    return @entries;
}

# _skill_config_hash($skill_name, %args)
# Reads and merges config/config.json from every participating layer of one installed skill.
# Input: skill repository name string and optional layers array reference already
# grouped by PathRegistry::installed_skill_entries, and optional only_key string
# selecting one top-level config domain before layer merging.
# Output: merged skill configuration hash reference.
sub _skill_config_hash {
    my ( $self, $skill_name, %args ) = @_;
    return {} if !defined $skill_name || $skill_name eq '';
    my @layers;
    if ( exists $args{layers} ) {
        return {} if ref( $args{layers} ) ne 'ARRAY';
        @layers = @{ $args{layers} };
    }
    else {
        @layers = $self->{paths}->skill_layers( $skill_name, include_disabled => 1 );
    }
    return {} if !@layers;
    my $merged = {};
    for my $skill_path (@layers) {
        my $config_file = File::Spec->catfile( $skill_path, 'config', 'config.json' );
        next if !-f $config_file;
        open my $fh, '<:raw', $config_file or die "Unable to read $config_file: $!";
        local $/;
        my $config = eval { json_decode(<$fh>) } || {};
        close $fh;
        return {} if ref($config) ne 'HASH';
        if ( defined $args{only_key} ) {
            $config = exists $config->{ $args{only_key} }
              ? { $args{only_key} => $config->{ $args{only_key} } }
              : {};
        }
        $merged = $self->_merge_hashes( $merged, $config );
    }
    return $merged;
}

# _skill_api_hash($skill_name, %args)
# Reads and merges config/api.json from every participating layer of one installed skill.
# Input: skill repository name string and optional layers array reference already
# grouped by PathRegistry::installed_skill_entries.
# Output: merged API auth configuration hash reference.
sub _skill_api_hash {
    my ( $self, $skill_name, %args ) = @_;
    return {} if !defined $skill_name || $skill_name eq '';
    my @layers;
    if ( exists $args{layers} ) {
        return {} if ref( $args{layers} ) ne 'ARRAY';
        @layers = @{ $args{layers} };
    }
    else {
        @layers = $self->{paths}->skill_layers( $skill_name, include_disabled => 1 );
    }
    return {} if !@layers;
    my $merged = {};
    for my $skill_path (@layers) {
        my $api_file = File::Spec->catfile( $skill_path, 'config', 'api.json' );
        next if !-f $api_file;
        $merged = $self->_merge_hashes( $merged, $self->_load_json_hash_file($api_file) );
    }
    return $merged;
}

# _normalize_api_keys($keys)
# Normalizes one layered API auth hash into trimmed secrets and ajax route lists.
# Input: hash reference keyed by API client name.
# Output: normalized hash reference with malformed entries removed.
sub _normalize_api_keys {
    my ( $self, $keys, %args ) = @_;
    return {} if ref($keys) ne 'HASH';
    my %normalized;
    for my $name ( keys %{$keys} ) {
        next if $name eq '';
        my $entry = $keys->{$name};
        next if ref($entry) ne 'HASH';
        my $disabled = $self->_api_key_disabled_flag($entry);
        if ($disabled) {
            $normalized{$name} = { disabled => 1 } if $args{preserve_disabled};
            next;
        }
        my $secret = defined $entry->{secret} && !ref( $entry->{secret} ) ? $entry->{secret} : '';
        $secret =~ s/^\s+//;
        $secret =~ s/\s+$//;
        next if $secret eq '';
        my $ajax = $self->_normalize_api_ajax_routes( $entry->{ajax} );
        $normalized{$name} = {
            secret => $secret,
            ajax   => $ajax,
        };
    }
    return \%normalized;
}

# _merge_api_key_hashes($left, $right)
# Merges layered API auth config while allowing a deeper layer to tombstone one
# inherited key entirely.
# Input: left and right hash references keyed by API client name.
# Output: merged hash reference.
sub _merge_api_key_hashes {
    my ( $self, $left, $right ) = @_;
    $left  ||= {};
    $right ||= {};
    my %merged = %{ $self->_normalize_api_keys( $left, preserve_disabled => 1 ) };
    my $normalized_right = $self->_normalize_api_keys( $right, preserve_disabled => 1 );
    for my $name ( keys %{$normalized_right} ) {
        my $entry = $normalized_right->{$name};
        if ( $entry->{disabled} ) {
            delete $merged{$name};
            next;
        }
        $merged{$name} = $entry;
    }
    return \%merged;
}

# _api_key_disabled_flag($entry)
# Returns whether one raw API config entry is an explicit child-layer
# tombstone. A JSON literal true/false on the flag field arrives as a
# blessed boolean reference (JSON::XS::is_bool detects it) and is unwrapped
# before the reference test, so "disabled": false keeps the key visible
# (DD-813); any other reference still counts as a tombstone.
# Input: API entry hash reference.
# Output: numeric boolean flag.
sub _api_key_disabled_flag {
    my ( $self, $entry ) = @_;
    return 0 if ref($entry) ne 'HASH';
    for my $field (qw(disabled _disabled)) {
        next if !exists $entry->{$field};
        my $value = $entry->{$field};
        $value = $value ? 1 : 0 if JSON::XS::is_bool($value);
        return 1 if ref($value);
        return 0 if !defined $value || $value eq '' || $value =~ /\A(?:0|false|no|off)\z/i;
        return 1;
    }
    return 0;
}

# _normalize_api_ajax_routes($routes)
# Normalizes one API auth ajax route allowlist into unique /ajax paths.
# Input: array reference of route strings.
# Output: normalized array reference with blank, duplicate, and non-/ajax routes removed.
sub _normalize_api_ajax_routes {
    my ( $self, $routes ) = @_;
    return [] if ref($routes) ne 'ARRAY';
    my @normalized;
    my %seen;
    for my $route ( @{$routes} ) {
        next if !defined $route || ref($route);
        $route =~ s/^\s+//;
        $route =~ s/\s+$//;
        next if $route eq '';
        next if $route !~ m{\A/ajax(?:/|\z)};
        next if $seen{$route}++;
        push @normalized, $route;
    }
    return \@normalized;
}

# _skill_collectors($entries)
# Expands installed skill config collectors into the managed fleet using repo-qualified names.
# Input: optional preloaded skill config-entry array reference; omitted calls
# load their own entries.
# Output: ordered list of collector job hash references.
sub _skill_collectors {
    my ( $self, $entries ) = @_;
    die "skill config entries must be an array reference\n"
      if defined $entries && ref($entries) ne 'ARRAY';
    my @jobs;
    my @skill_config_entries = defined $entries ? @{$entries} : $self->_skill_config_entries;
    die "skill config entries must contain hash references\n"
      if grep { ref($_) ne 'HASH' } @skill_config_entries;
    for my $entry (@skill_config_entries) {
        my $collectors = $entry->{config}{collectors};
        next if ref($collectors) ne 'ARRAY';
        for my $job ( @{$collectors} ) {
            next if ref($job) ne 'HASH';
            next if !defined $job->{name} || $job->{name} eq '';
            my $qualified_name = $job->{name} =~ /^\Q$entry->{skill_name}\E\./
              ? $job->{name}
              : $entry->{skill_name} . '.' . $job->{name};
            push @jobs,
              {
                %{$job},
                name       => $qualified_name,
                skill_name => $entry->{skill_name},
                skill_root => $entry->{skill_root},
              };
        }
    }
    return @jobs;
}

1;

__END__

=head1 NAME

Developer::Dashboard::Config - merged configuration loader

=head1 SYNOPSIS

  my $config = Developer::Dashboard::Config->new(files => $files, paths => $paths);
  my $merged = $config->merged;

=head1 DESCRIPTION

This module loads and merges global and repo-local configuration for Developer
Dashboard. Matching collector and provider entries merge by logical identity,
so deeper layers can override fields such as C<interval> or nested
C<indicator> metadata without discarding inherited defaults.

=head1 METHODS

=head2 new, for_paths, for_path_config, load_global, save_global, load_repo, merged, collectors, path_aliases, global_path_aliases, watchdog_restart_limit, watchdog_restart_window_seconds, watchdog_stall_grace_seconds, web_workers, save_global_web_workers, ssl_validity_days, web_settings, save_global_web_settings, save_global_path_alias, remove_global_path_alias, docker_config, api_keys, api_registry, writable_api_registry, save_writable_api_registry, providers

Load and expose configuration domains used by the runtime.

C<for_path_config($paths)> creates a lightweight configuration view bound to a
C<Developer::Dashboard::PathRegistry>. Configuration lookup and persistence
resolve their targets directly through that registry, so prompt collector
reads and path CLI alias operations can use this constructor without creating
a C<Developer::Dashboard::FileRegistry>. Use C<for_paths($paths)> when the
caller needs the established combined Config/FileRegistry object shape.

C<merged(skill_config_entries_out =E<gt> \@entries)> fills the supplied array
reference with the skill configuration entries actually read while creating
the merged result. This allows a caller that needs both the merged config and
a skill-specific view, such as C<collectors()>, to reuse those entries without
reading every skill's C<config.json> a second time. Ordinary callers can omit
this option and retain the same return value and read behavior.

C<load_global(skill_config_entries_out =E<gt> \@entries)> provides the same
entry-capture behavior for callers that load only global and skill config,
without loading repo-local configuration.

C<collectors(merged_config =E<gt> $merged, skill_config_entries =E<gt> \@entries)>
accepts that same pair so a request that already loaded its complete
configuration can assemble collector jobs without scanning skill config files
again. The two arguments must be supplied together; malformed or partial
snapshots are rejected. C<web_settings(merged_config =E<gt> $merged)> similarly
derives web settings and SSL validity from a caller's merged snapshot, or loads
one itself when no snapshot is supplied.

The watchdog_restart_limit(), watchdog_restart_window_seconds(), and
watchdog_stall_grace_seconds() methods (DD-624) expose the collector
watchdog's restart-limit/window/stall-grace tunables via config.json's
C<watchdog> section (keys C<restart_limit>, C<restart_window_seconds>, and
C<stall_grace_seconds>), so they no longer require reading source or setting
an env var to discover or change:

  { "watchdog": { "restart_limit": 5, "restart_window_seconds": 600, "stall_grace_seconds": 20 } }

Each returns C<undef> when unset or invalid so
L<Developer::Dashboard::RuntimeManager>'s own tunable getters can fall through
to their env-var check (still the top-precedence override) and then their
hardcoded default.

Collector and API-key views gather skill metadata through
C<PathRegistry::installed_skill_entries>, which returns grouped layer roots in
one inventory pass. Config then merges each skill's files in the same
home-to-project order as before without repeating a full installed-skill root
scan for every individual skill. Direct C<_skill_config_hash($name)> and
C<_skill_api_hash($name)> calls retain their original lookup and merge behavior.

The web_settings() and save_global_web_settings() methods manage web service settings
including host, port, workers, ssl flag, the persisted C<no_editor> read-only
browser flag, and optional C<ssl_subject_alt_names> entries used to extend the
generated HTTPS certificate. C<ssl_validity_days> sets how long a generated
self-signed certificate is valid, defaulting to 365 when unset or unusable; it
is deliberately not capped, because the 398-day ceiling browsers enforce applies
to certificates issued by publicly trusted CAs and not to a self-signed
localhost certificate. These settings persist across restart, so
d2 restart inherits the previous serve session configuration.
C<Developer::Dashboard::Web::App> creates a lazy snapshot for each request and
passes it to these accessors and collector assembly. The snapshot is discarded
when the request ends, so it avoids duplicate reads within a route without
hiding config edits from subsequent requests.
The api_keys() and api_registry() methods merge layered runtime and installed-skill
F<config/api.json> files into the exact saved C</ajax/...> machine-auth
allowlist used by the web backend. The writable_api_registry() and
save_writable_api_registry() methods operate on only the deepest writable
runtime layer so CLI management commands can update the correct OOP config
target without rewriting inherited parents.

The path_aliases() method (DD-977) and file_aliases() method (DD-978) also
surface every installed skill's own F<config/config.json>
C<path_aliases>/C<file_aliases> block, each name qualified by its skill
(C<E<lt>skillE<gt>.E<lt>aliasE<gt>>) unless already qualified - the same
convention collectors() already applies to skill-contributed collector names
via _skill_collectors(). A skill's own path_aliases/file_aliases already
merge across every DD-OOP-LAYER that skill participates in (the same
recursive _merge_hashes behavior), so layer precedence stays consistent.
Path-alias reads project only the C<path_aliases> domain before merging each
skill layer; unrelated config fields and underscored skill namespaces do not
need to be recursively copied for this command.

save_global_path_alias(), save_global_file_alias(), save_skill_path_alias()
and save_skill_file_alias() (DD-1005) accept optional C<create> and C<mode>
opts for lazy path/file creation: passing C<create =E<gt> 1> stores the
alias as a metadata hash (C<{path=E<gt>...,create=E<gt>1,mode=E<gt>...}>)
instead of a bare path string, which C<Developer::Dashboard::PathRegistry>'s
resolve_dir() and C<Developer::Dashboard::FileRegistry>'s resolve_file()
detect and act on (creating the missing target - a directory for a path
alias, only the parent directory for a file alias - on first resolution).
An alias saved without C<create> stores and reads back exactly as it did
before this feature existed.

=for comment FULL-POD-DOC START

=head1 PURPOSE

This module owns runtime configuration files such as F<config/config.json>,
F<config/api.json>, path aliases, web settings, collector definitions, and
feature-specific config trees. It loads the effective config through
C<DD-OOP-LAYERS> and writes changes back to the deepest participating runtime
root.

=head1 WHY IT EXISTS

It exists because configuration has to obey the same layered runtime rules as pages, hooks, and state. Centralizing config lookup and writes prevents commands from accidentally ignoring project-local overrides or overwriting the wrong runtime layer.

=head1 WHEN TO USE

Use this file when changing config schema defaults, alias persistence, collector definitions from config, or any feature that reads or writes under F<config/> in the runtime tree.

=head1 HOW TO USE

Construct it with the file registry and path registry, then use the accessor
and persistence methods instead of reading config JSON directly. New
config-backed features should register their data under the appropriate
runtime config directory and let this module handle loading rules. Matching
collectors merge by C<name>, so a config entry such as C<housekeeper> can
override only C<interval> or C<indicator> while still inheriting the built-in
collector C<code> and C<cwd>.

=head1 WHAT USES IT

It is used by init flows, path alias commands, auth/session bootstrap, collector refresh, web server settings, and release/integration tests that verify runtime config behavior.

=head1 EXAMPLES

Example 1:

  perl -Ilib -MDeveloper::Dashboard::Config -e 1

Do a direct compile-and-load check against the module from a source checkout.

Example 2:

  prove -lv t/06-env-overrides.t t/18-web-service-config.t

Run the focused regression tests that most directly exercise this module's behavior.

Example 3:

  HARNESS_PERL_SWITCHES=-MDevel::Cover prove -lr t

Recheck the module under the repository coverage gate rather than relying on a load-only probe.

Example 4:

  prove -lr t

Put any module-level change back through the entire repository suite before release.


=for comment FULL-POD-DOC END

=head1 HTTPS AND CERTIFICATES

What the dashboard issues, reuses, and refuses. This section describes the
TLS model as it stands: where the certificate comes from, when it is
regenerated, what it covers, and what enabling SSL changes about who is
treated as an administrator. It is system-scoped: it describes the
behaviour, not any ticket that changed it. The C<web.*> settings it names
live in this module; generation itself lives in C<Web::Server>.

=head2 The certificate is self-signed, per-user, and regenerated on demand

C<Web::Server::generate_self_signed_cert> writes C<server.crt> and
C<server.key> into the home runtime layer's C<certs/> directory, located
through C<_ssl_certificate_directory> and C<PathRegistry>. The home
directory is resolved from C<HOME>, then C<USERPROFILE>, then
C<HOMEDRIVE>+C<HOMEPATH>, so HTTPS also starts on a Windows session, which
exports no C<HOME>.

There is no CA, no enrolment, and nothing to install. The certificate is
generated the first time it is needed and reused after that -- but only
while it still satisfies the expected profile.

=head2 Reuse is conditional, and the condition includes expiry

An existing certificate is reused only if
C<_ssl_cert_has_expected_profile> passes. That function checks, in order:

=over

=item *

C<basicConstraints> is C<critical, CA:FALSE>, read with
C<openssl x509 -noout -text>

=item *

C<extendedKeyUsage> is TLS Web Server Authentication, same mechanism

=item *

C<keyUsage> is C<critical, Digital Signature, Key Encipherment>, same
mechanism

=item *

every expected SAN verifies, with C<openssl verify -verify_hostname> /
C<-verify_ip>, once per SAN

=back

That last row is what makes expiry self-healing, and it is easy to miss.
There is no explicit expiry check anywhere in the file -- no C<notAfter>
comparison, no C<-checkend>. Expiry is caught because C<openssl verify>
evaluates the validity period as part of verification: an expired
certificate fails with "error 10 at 0 depth lookup: certificate has
expired", the profile check returns false, both files are unlinked, and a
fresh certificate is issued.

So rotation exists. It is a consequence of the SAN verification loop
rather than a feature written for the purpose, which is precisely why
reading the file for the word "expiry" finds nothing and suggests the
opposite.

The limit of that guarantee: rotation happens at certificate-generation
time, which means at server start. A long-running server that was started
before expiry keeps serving the expired certificate until it is restarted,
and nothing warns as expiry approaches.

The verify loop is skipped if the expected-SAN list is empty -- which
cannot happen, because C<_ssl_expected_subject_alt_names> always seeds
C<localhost>, C<127.0.0.1> and C<::1> before adding anything
caller-supplied.

=head2 What the certificate covers

Always C<localhost>, C<127.0.0.1>, C<::1>, plus the concrete bind host and
any C<web.ssl_subject_alt_names> entries. Wildcards are dropped and
duplicates collapse case-insensitively. A changed SAN set fails the
profile check and forces regeneration, so adding an alias to config is
enough -- no manual reissue.

=head2 Validity period and the 398-day rule that does not apply here

Public certificate authorities are held to a maximum lifetime -- 398 days
since Chrome 85, with Apple recommending 397 -- and browsers reject
publicly-trusted certificates that exceed it.

That limit does not govern this certificate. Chromium's own documentation
scopes the requirement to TLS server certificates from publicly trusted
CAs, and states it does not apply to locally-operated CAs that have been
manually configured. A self-signed localhost certificate is outside it.

The consequence for anything configurable here is a design rule rather
than a number: warn, never clamp. Refusing or silently shortening an
operator's chosen validity would enforce a rule that does not apply to
them, and would do it invisibly. Telling them what browsers require of
public certificates, and why their certificate is not one, leaves the
decision where it belongs.

=head3 There is a second ceiling, and it is the one that bites

The paragraphs above are about the 398-day rule, and they are correct:
that rule does not reach this certificate. Apple's own page on the change
says so in terms -- the 398-day maximum applies to TLS server certificates
issued from preinstalled root CAs, and "this change will not affect
certificates issued from user-added or administrator-added Root CAs."

But Safari still refuses a certificate that is long enough, even from a
user-added root. Independent testing found 398 days accepted, 800 days
accepted, 1592 days rejected, with the boundary located by half-interval
search at roughly 825 days. That figure is somebody's measurement rather
than a published limit, and it has not been reproduced here -- treat it as
"there is a ceiling near two years on Apple platforms", not as a
specification.

So the honest warning for a large C<web.ssl_validity_days> is not "the
398-day limit does not apply to you" on its own. That sentence is true and
reassuring and would leave an operator who set 3650 wondering why Safari
rejects a certificate they were told was fine. The warning should say both
halves: the public-CA rule does not govern a self-signed local
certificate, and Apple platforms appear to stop honouring one somewhere
around two years regardless.

Chromium is the more permissive of the two here, which is the opposite of
the direction one might assume from Apple's stricter public-CA posture.

=head2 Enabling SSL changes the trust model, not just the transport

This is the part most likely to surprise someone reading the auth code
alone.

Without SSL, a request arriving from loopback with a numeric
C<127.0.0.0/8> literal (strict 0-255 octets) or C<::1> is automatically an
administrator. Hostnames that merely resolve to loopback are never trusted
-- that is deliberate DNS-rebinding protection.

With SSL enabled, the loopback-admin shortcut is disabled entirely. The
server runs a loopback front-proxy to an internal HTTPS backend
(C<DEVELOPER_DASHBOARD_SSL_PROXIED>), and because every request then
arrives from the proxy, every browser client needs a helper login. Turning
on HTTPS therefore turns on authentication, and a setup that worked
without credentials will start asking for them.

=head2 Where this lives

=over

=item generation, reuse, profile check

C<Web::Server>

=item SAN normalisation and expectations

C<Web::Server>

=item certificate directory resolution

C<Web::Server> via C<PathRegistry>

=item C<web.*> settings, including SAN aliases

C<Config>

=item trust decisions and helper sessions

C<Web::App>

=back

=head2 A running server does not notice its own certificate expiring (DD-651)

Regeneration is real but has a narrower trigger than it looks:
C<generate_self_signed_cert> reuses an existing certificate only when
C<_ssl_cert_has_expected_profile> passes, and that check ends in an
C<openssl verify> whose exit status is tested -- C<verify> validates
dates, so an expired certificate correctly fails the profile check and
gets regenerated.

But regeneration only runs when C<generate_self_signed_cert> is called,
which is at server start. An instance already running when its certificate
expires under it keeps serving the expired one until somebody restarts it.
With the default 365-day validity (configurable under C<web.*>, see
above), that is a once-a-year event that arrives with no warning -- and
the only fix, a restart, is one nobody knows to perform because nothing
said anything was wrong.

The exposure is sharper under SSL than it first looks: with the
loopback-admin shortcut disabled once SSL is on (see above), there is no
trusted-local path that degrades gracefully past a certificate error --
every browser client is already going through the helper-login path this
section describes, so an expired certificate does not merely look
untrusted, it blocks the one path an operator would use to notice and fix
it.

C<dashboard doctor> closes the visibility gap, not the rotation gap: it
reads the active certificate's own C<notAfter> (via
C<openssl x509 -noout -enddate>, never from config or a generation
timestamp) and reports a warning inside a configurable window
(C<web.ssl_warn_days>, default 30) or a failure once past C<notAfter> --
the two are distinguishable outcomes because they call for different
actions, "plan a restart" versus "restart now". A certificate that does
not exist raises nothing at all: that is the normal, SSL-never-used state,
not a finding. A certificate that is present but cannot be parsed
(C<openssl x509> exits non-zero) is reported as its own outcome, distinct
from valid, near-expiry, and expired -- a checker that cannot look must
not report clean.

=cut
