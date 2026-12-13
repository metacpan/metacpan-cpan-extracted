package Developer::Dashboard::SkillManager;

use strict;
use warnings;

our $VERSION = '6.58';

use Config ();
use Cwd qw(realpath);
use File::Copy qw(copy);
use File::Path qw(make_path remove_tree);
use File::Spec;
use File::Basename qw(basename dirname);
use File::Find qw(find);
use File::Temp qw(tempdir);
use Capture::Tiny qw(capture);
use IO::Handle ();
use IO::Select;
use IPC::Open3;
use JSON::XS qw(decode_json encode_json);
use Symbol qw(gensym);
use Time::HiRes ();
use Developer::Dashboard::Platform qw(command_in_path command_in_path_direct passwd_home_directory);
use Developer::Dashboard::PathRegistry;
use Developer::Dashboard::PathIdentity qw(current_working_directory);
use Developer::Dashboard::StreamDrain qw(_drain_ready_handle _drain_child_streams_windows);

# new()
# Creates a SkillManager instance to handle skill installation, updates, uninstalls.
# The home chain reads HOME, then the Windows USERPROFILE variable, and only
# then the guarded passwd lookup, so a Windows session with no HOME resolves its
# profile directory instead of aborting inside an unimplemented passwd function.
# Input: class name with optional paths, progress callback, skip_tests flag,
# and remote clone_branch string.
# Output: SkillManager object; optional clone_branch selects the branch for
# remote skill installs and overrides an existing checkout's branch.
sub new {
    my ( $class, %args ) = @_;
    my $paths = $args{paths};
    if ( !$paths ) {
        my $home = $ENV{HOME} || $ENV{USERPROFILE} || passwd_home_directory($>);
        die 'Missing home directory' if !$home;
        $paths = Developer::Dashboard::PathRegistry->new(
            home            => $home,
            workspace_roots => [],
            project_roots   => [],
        );
    }

    return bless {
        paths      => $paths,
        progress   => $args{progress},
        skip_tests => $args{skip_tests} ? 1 : 0,
        clone_branch => $args{clone_branch},
    }, $class;
}

# install_progress_tasks()
# Returns the ordered task list shown for one d2 skills install run.
# Input: none.
# Output: array reference of progress task hashes.
sub install_progress_tasks {
    return [
        { id => 'fetch_source',         label => 'Fetch skill source' },
        { id => 'prepare_layout',       label => 'Prepare skill layout' },
        { id => 'install_aptfile',      label => 'Install aptfile dependencies' },
        { id => 'install_apkfile',      label => 'Install apkfile dependencies' },
        { id => 'install_dnfile',       label => 'Install dnfile dependencies' },
        { id => 'install_wingetfile',   label => 'Install wingetfile dependencies' },
        { id => 'install_brewfile',     label => 'Install brewfile dependencies' },
        { id => 'install_package_json', label => 'Install package.json dependencies' },
        { id => 'install_requirements_txt', label => 'Install requirements.txt dependencies' },
        { id => 'install_cpanfile',     label => 'Install cpanfile dependencies' },
        { id => 'install_cpanfile_local', label => 'Install cpanfile.local dependencies' },
        { id => 'install_makefile',     label => 'Install Makefile dependencies' },
        { id => 'install_dockerfile', label => 'Install dockerfile dependencies' },
        { id => 'install_ddfile',       label => 'Install ddfile dependencies' },
        { id => 'install_ddfile_local', label => 'Install ddfile.local dependencies' },
    ];
}

# dependency_progress_tasks_for_skill_path($skill_path)
# Returns the ordered dependency-task list that should be shown for one
# installed skill after its manifest files are known on disk.
# Input: absolute skill root directory path.
# Output: array reference of applicable progress task hashes.
sub dependency_progress_tasks_for_skill_path {
    my ( $self, $skill_path ) = @_;
    my %wanted = map { $_ => 1 } $self->_dependency_progress_task_ids_for_skill_path($skill_path);
    my @tasks = grep { $wanted{ $_->{id} } } @{ install_progress_tasks() };
    return \@tasks;
}

# install_progress_tasks_for_sources(@sources)
# Returns the ordered source-level task list shown for multi-skill install and
# bare update-all runs.
# Input: skill source strings in the order they will be installed.
# Output: array reference of progress task hashes.
sub install_progress_tasks_for_sources {
    my ( $class, @sources ) = @_;
    my @tasks;
    my $idx = 0;
    for my $source (@sources) {
        next if !defined $source || $source eq '';
        push @tasks, {
            id    => 'install_source_' . $idx,
            label => 'Install/update ' . $source,
        };
        $idx++;
    }
    return \@tasks;
}

# install($source)
# Installs or reinstalls a skill into the deepest participating DD-OOP-LAYERS
# skills root.
# Input: Git URL, shorthand GitHub skill name, owner/repo shorthand, or direct
# local checked-out repository path.
# Output: hash ref with success status and repo name.
sub install {
    my ( $self, $source ) = @_;
    return { error => 'Missing skill source' } if !$source;
    my $result = $self->_install_to_skills_root( $source, $self->{paths}->skills_root );
    return $result if $result->{error};
    my $gitignore_registration = $self->_register_home_gitignore_skill( $result->{repo_name} );
    return $gitignore_registration if $gitignore_registration->{error};
    $result->{registered_gitignore} = $gitignore_registration->{gitignore} if defined $gitignore_registration->{gitignore};
    $result->{registered_gitignore_entry} = $gitignore_registration->{registered}
      if exists $gitignore_registration->{registered};
    return $result if $ENV{DEVELOPER_DASHBOARD_SKIP_SKILL_REGISTRY};
    my $registration = $self->_register_root_ddfile_source($source);
    return $registration if $registration->{error};
    $result->{registered_ddfile} = $registration->{ddfile};
    $result->{registered_ddfile_entry} = $registration->{registered};
    return $result;
}

# install_many(@sources)
# Installs or reinstalls multiple explicit skill sources in the order supplied
# by the operator.
# Input: one or more Git URLs, shorthand GitHub names, owner/repo shorthands,
# or direct local checked-out repository paths.
# Output: hash ref with batch success status, original sources, and individual
# install results, or an error hash that includes completed results.
sub install_many {
    my ( $self, @sources ) = @_;
    @sources = grep { defined && $_ ne '' } @sources;
    return { error => 'Missing skill source' } if !@sources;

    my @results;
    my $idx = 0;
    for my $source (@sources) {
        my $task_id = 'install_source_' . $idx;
        $self->_progress_emit( { task_id => $task_id, status => 'running', label => "Install/update $source" } );
        my $result = $self->install($source);
        push @results, $result;
        if ( $result->{error} ) {
            $self->_progress_emit( { task_id => $task_id, status => 'failed', label => "Install/update $source" } );
            return {
                error   => "Failed to install skill source $source: $result->{error}",
                source  => $source,
                sources => \@sources,
                results => \@results,
            };
        }
        $self->_progress_emit( { task_id => $task_id, status => 'done', label => $self->_install_result_progress_label($source, $result) } );
        $idx++;
    }

    return {
        success => 1,
        sources => \@sources,
        results => \@results,
        message => @sources == 1 ? 'Installed skill successfully' : 'Installed skills successfully',
    };
}

# install_from_ddfiles($base_dir)
# Installs or reinstalls every skill source listed in ddfile and ddfile.local
# under one directory, processing ddfile first and ddfile.local second.
# Input: absolute or relative directory path that may contain ddfile manifests.
# Output: hash ref describing the completed manifest-driven install operations.
sub install_from_ddfiles {
    my ( $self, $base_dir ) = @_;
    $base_dir ||= '.';
    my $root = realpath($base_dir);
    $root = $base_dir if !$root;
    my $ddfile = File::Spec->catfile( $root, 'ddfile' );
    my $ddfile_local = File::Spec->catfile( $root, 'ddfile.local' );
    return { error => "No ddfile or ddfile.local found under $root" }
      if !-f $ddfile && !-f $ddfile_local;

    my @operations;

    my $global_result = $self->_install_manifest_file(
        $ddfile,
        manifest_name => 'ddfile',
        skills_root   => File::Spec->catdir( $self->{paths}->home_runtime_root, 'skills' ),
        operations    => \@operations,
    );
    return $global_result if $global_result->{error};

    my $local_result = $self->_install_manifest_file(
        $ddfile_local,
        manifest_name => 'ddfile.local',
        skills_root   => File::Spec->catdir( $root, 'skills' ),
        operations    => \@operations,
    );
    return $local_result if $local_result->{error};

    return {
        success    => 1,
        base_dir   => $root,
        operations => \@operations,
        message    => 'Installed skills from ddfile manifests successfully',
    };
}

# install_registered_skills()
# Reinstalls or updates every skill source listed in the home runtime ddfile.
# Input: none.
# Output: hash ref describing completed root-ddfile update operations or an
# error hash when the root registry is missing or empty.
sub install_registered_skills {
    my ($self) = @_;
    my $home_root = $self->{paths}->home_runtime_root;
    my $ddfile = File::Spec->catfile( $home_root, 'ddfile' );
    return { error => "No root ddfile found under $home_root; install a skill first or pass a skill source" }
      if !-f $ddfile;
    return { error => "Root ddfile $ddfile does not list any skills to install" }
      if !$self->_root_ddfile_has_sources($ddfile);

    my @operations;
    my $result = $self->_install_manifest_file(
        $ddfile,
        manifest_name => 'ddfile',
        skills_root   => File::Spec->catdir( $home_root, 'skills' ),
        operations    => \@operations,
        progress      => 1,
    );
    return $result if $result->{error};

    return {
        success    => 1,
        base_dir   => $home_root,
        ddfile     => $ddfile,
        operations => \@operations,
        message    => 'Installed registered skills from the home root ddfile successfully',
    };
}

# registered_skill_sources()
# Reads the home root ddfile and returns the installable skill sources it lists.
# Input: none.
# Output: list of non-comment source strings, or an empty list when absent.
sub registered_skill_sources {
    my ($self) = @_;
    my $ddfile = File::Spec->catfile( $self->{paths}->home_runtime_root, 'ddfile' );
    return () if !-f $ddfile;
    return $self->_dependency_file_lines($ddfile);
}

# uninstall($repo_name)
# Removes the effective layered skill instance completely from its active skills
# root.
# Input: skill repo name.
# Output: hash ref with success status.
sub uninstall {
    my ( $self, $repo_name ) = @_;
    
    return { error => 'Missing repo name' } if !$repo_name;
    
    my $skill_path = $self->get_skill_path( $repo_name, include_disabled => 1 );
    return { error => "Skill '$repo_name' not found" } if !defined $skill_path || !-d $skill_path;
    my $real_path = realpath($skill_path);
    my $inside_layer = 0;
    for my $skills_root ( $self->{paths}->skills_roots ) {
        my $real_root = realpath($skills_root);
        next if !defined $real_root;
        if ( index( $real_path, $real_root . '/' ) == 0 ) {
            $inside_layer = 1;
            last;
        }
    }
    return { error => "Refusing to uninstall path outside skills root: $skill_path" } if !$inside_layer;

    my $error;
    remove_tree( $skill_path, { error => \$error } );
    if ( @$error ) {
        return { error => "Failed to uninstall skill: " . join( ', ', @$error ) };
    }

    my $registration = $self->_unregister_root_ddfile_source($repo_name);
    return $registration if $registration->{error};

    return {
        success                     => 1,
        repo_name                   => $repo_name,
        message                     => "Skill '$repo_name' uninstalled successfully",
        unregistered_ddfile         => $registration->{ddfile},
        unregistered_ddfile_entries => $registration->{removed},
    };
}

# update($repo_name)
# Pulls latest changes from the skill's Git repository.
# Input: skill repo name.
# Output: hash ref with success status.
sub update {
    my ( $self, $repo_name ) = @_;
    
    return { error => 'Missing repo name' } if !$repo_name;
    
    my $skill_path = $self->get_skill_path( $repo_name, include_disabled => 1 );
    return { error => "Skill '$repo_name' not found" } if !defined $skill_path || !-d $skill_path;

    my ( $stdout, $stderr, $exit ) = capture {
        system( 'git', '-C', $skill_path, 'pull', '--ff-only' );
    };
    if ( $exit != 0 ) {
        return { error => "Failed to update skill: $stderr" };
    }

    $self->_prepare_skill_layout($skill_path);
    my $dependency = $self->_install_skill_dependencies($skill_path);
    return $dependency if $dependency->{error};

    return {
        success   => 1,
        repo_name => $repo_name,
        message   => "Skill '$repo_name' updated successfully",
        metadata  => $self->_skill_metadata( $repo_name, $skill_path ),
    };
}

# enable($repo_name)
# Re-enables an installed skill by removing its disabled marker.
# Input: skill repo name.
# Output: hash ref with success status, enabled flag, and metadata.
sub enable {
    my ( $self, $repo_name ) = @_;
    return { error => 'Missing repo name' } if !$repo_name;

    my $skill_path = $self->get_skill_path( $repo_name, include_disabled => 1 );
    return { error => "Skill '$repo_name' not found" } if !$skill_path;

    my $marker = $self->_disabled_marker_path($skill_path);
    if ( -f $marker ) {
        unlink $marker or return { error => "Unable to remove disabled marker for skill '$repo_name': $!" };
    }

    return {
        success   => 1,
        repo_name => $repo_name,
        enabled   => JSON::XS::true(),
        message   => "Skill '$repo_name' enabled successfully",
        metadata  => $self->_skill_metadata( $repo_name, $skill_path ),
    };
}

# disable($repo_name)
# Disables an installed skill without uninstalling it.
# Input: skill repo name.
# Output: hash ref with success status, enabled flag, and metadata.
sub disable {
    my ( $self, $repo_name ) = @_;
    return { error => 'Missing repo name' } if !$repo_name;

    my $skill_path = $self->get_skill_path( $repo_name, include_disabled => 1 );
    return { error => "Skill '$repo_name' not found" } if !$skill_path;

    my $marker = $self->_disabled_marker_path($skill_path);
    open my $fh, '>', $marker or return { error => "Unable to write disabled marker for skill '$repo_name': $!" };
    print {$fh} "disabled\n";
    close $fh;
    $self->{paths}->secure_file_permissions($marker);

    return {
        success   => 1,
        repo_name => $repo_name,
        enabled   => JSON::XS::false(),
        message   => "Skill '$repo_name' disabled successfully",
        metadata  => $self->_skill_metadata( $repo_name, $skill_path ),
    };
}

# list()
# Lists all installed skills with metadata.
# Input: none.
# Output: array ref of skill metadata hashes.
sub list {
    my ($self) = @_;
    my @skills;

    for my $skill_path ( $self->{paths}->installed_skill_roots( include_disabled => 1 ) ) {
        my $entry = basename($skill_path);
        push @skills, $self->_skill_metadata( $entry, $skill_path );
    }

    return \@skills;
}

# get_skill_path($repo_name)
# Returns the full path to an installed skill.
# Input: skill repo name.
# Output: skill path string or undef.
sub get_skill_path {
    my ( $self, $repo_name, %args ) = @_;
    return if !$repo_name;

    for my $skill_path ( $self->{paths}->installed_skill_roots(%args) ) {
        next if basename($skill_path) ne $repo_name;
        return $skill_path;
    }
    return;
}

# is_enabled($repo_name)
# Reports whether an installed skill is enabled for runtime lookup.
# Input: skill repo name.
# Output: boolean true for enabled installed skills, false otherwise.
sub is_enabled {
    my ( $self, $repo_name ) = @_;
    return 0 if !$repo_name;
    my $skill_path = $self->get_skill_path( $repo_name, include_disabled => 1 ) or return 0;
    return $self->_skill_disabled($skill_path) ? 0 : 1;
}

# usage($repo_name)
# Returns detailed usage metadata for one installed skill even when disabled.
# Input: skill repo name.
# Output: hash ref with detailed skill metadata or an error hash.
sub usage {
    my ( $self, $repo_name ) = @_;
    return { error => 'Missing repo name' } if !$repo_name;
    my $skill_path = $self->get_skill_path( $repo_name, include_disabled => 1 );
    return { error => "Skill '$repo_name' not found" } if !$skill_path;
    return $self->_skill_usage( $repo_name, $skill_path );
}

# _extract_repo_name($source)
# Extracts repository name from various Git URL formats. This is a parser, not
# a validator: sources such as owner/.., file:///x/.. or git@github.com:owner/..
# legitimately yield a '..' segment, so every caller that joins the result onto
# a directory must first clear it through _is_safe_skill_name.
# A file:// URL carrying a Windows path (file://C:\.. or file:///C:/..) splits
# on backslashes as well as forward slashes, so the last path segment is the name
# and not the whole drive path.
# Input: Git URL string or local directory path.
# Output: repo name or undef.
sub _extract_repo_name {
    my ($url) = @_;

    return if !$url;
    return basename($url) if -d $url;

    if ( $url =~ m{\Afile://(.*)\z} ) {
        my $path = $1;
        $path =~ s{\Alocalhost}{}i;
        $path =~ s{[\\/]+\z}{};
        my ($name) = $path =~ m{([^\\/]+)\z};
        return if !defined $name || $name eq '';
        $name =~ s{\.git\z}{};
        return $name;
    }

    # Extract from: git@github.com:user/repo-name.git
    if ( $url =~ m{/([^/]+?)(\.git)?$} ) {
        my $name = $1;
        return $name;
    }

    return;
}

# _is_safe_skill_name($name)
# Reports whether one derived skill repository name is exactly one ordinary
# relative path segment, so joining it onto a skills root can never address
# anything but a direct child of that root. File::Spec->catdir never collapses
# a parent-directory component, so this whitelist is what keeps '..' out.
# Input: candidate skill repository name string.
# Output: boolean true for a single validated segment, false otherwise.
sub _is_safe_skill_name {
    my ($name) = @_;
    my @segments = Developer::Dashboard::PathRegistry::validated_path_segments($name);
    return @segments == 1 ? 1 : 0;
}

# _resolve_path_symlinks($path)
# Resolves every symlink component of one path, component by component,
# returning the fully resolved path, or undef when a link cannot be read
# or the resolution would recurse too deep. Cwd::realpath does not resolve
# symlinks on Windows (it canonicalises dots and case only), so a plain
# realpath cannot tell that a planted link escapes the skills root. On
# Unix realpath already resolves links, so this walk is a no-op there: no
# component is ever a symlink the walk needs to replace.
# Input: absolute or relative path string.
# Output: resolved path string, or undef.
sub _resolve_path_symlinks {
    my ( $path, $depth ) = @_;
    $depth //= 0;
    return undef if $depth > 40;
    return $path if !defined $path || $path eq '';
    my ( $vol, $dirs, $file ) = File::Spec->splitpath($path);
    my @parts = File::Spec->splitdir($dirs);
    push @parts, $file if defined $file && $file ne '';
    my $current = File::Spec->file_name_is_absolute($path)
        ? File::Spec->catpath( $vol, File::Spec->rootdir(), '' )
        : current_working_directory();
    for my $i ( 0 .. $#parts ) {
        my $part = $parts[$i];
        next if !defined $part || $part eq '' || $part eq '.';
        if ( $part eq '..' ) {
            $current = dirname($current);
            next;
        }
        $current = File::Spec->catdir( $current, $part );
        next if !-l $current;
        my $target = readlink($current);
        return undef if !defined $target;
        my $resolved = File::Spec->file_name_is_absolute($target)
            ? $target
            : File::Spec->catdir( dirname($current), $target );
        my @rest = @parts[ $i + 1 .. $#parts ];
        my $rejoined
            = @rest ? File::Spec->catdir( $resolved, @rest ) : $resolved;
        return _resolve_path_symlinks( $rejoined, $depth + 1 );
    }
    return $current;
}

# _strict_directory($path)
# Whether one path names an existing directory, checking each component
# in turn. Win32 stat() forgives a '..' after a component that does not
# exist, so '-d "owner/.."' is true on Windows even when there is no
# 'owner'; walking the components and requiring each one to exist as a
# directory matches Unix '-d' on every platform.
# Input: path string.
# Output: boolean true when the path is an existing directory.
sub _strict_directory {
    my ($path) = @_;
    return 0 if !defined $path || $path eq '';
    my ( $vol, $dirs, $file ) = File::Spec->splitpath($path);
    my @parts = File::Spec->splitdir($dirs);
    push @parts, $file if defined $file && $file ne '';
    my $current = File::Spec->file_name_is_absolute($path)
        ? File::Spec->catpath( $vol, File::Spec->rootdir(), '' )
        : current_working_directory();
    for my $part (@parts) {
        next if !defined $part || $part eq '' || $part eq '.';
        if ( $part eq '..' ) {
            $current = dirname($current);
            next;
        }
        $current = File::Spec->catdir( $current, $part );
        return 0 if !-d $current;
    }
    return 1;
}

# _install_path_contained($skill_path, $skills_root)
# Reports whether one install destination resolves to somewhere strictly
# beneath its skills root, following symlinks so a planted link cannot
# redirect the pre-install removal or the checkout that follows it out of
# the tree. Symlink components are resolved by a readlink walk first,
# because realpath does not resolve them on Windows; a destination that
# does not exist yet is then checked lexically against the root, which is
# sound once its links are resolved. A destination whose resolved target
# cannot be established is refused rather than assumed safe.
# Input: candidate installed skill path and its skills root directory path.
# Output: boolean true when the destination is safe to remove and write.
sub _install_path_contained {
    my ( $self, $skill_path, $skills_root ) = @_;
    my $root_real = realpath($skills_root);
    return 0 if !defined $root_real;
    my $resolved = _resolve_path_symlinks($skill_path);
    return 0 if !defined $resolved;
    my $path_real = realpath($resolved);
    if ( !defined $path_real ) {
        # Not yet created: realpath cannot resolve it, so compare the
        # symlink-resolved lexical path against the root instead.
        $path_real = $resolved;
    }
    $root_real =~ s{\\}{/}g;
    $path_real =~ s{\\}{/}g;
    if ( $^O eq 'MSWin32' ) {
        $root_real = lc $root_real;
        $path_real = lc $path_real;
    }
    return index( $path_real, $root_real . '/' ) == 0 ? 1 : 0;
}

# _normalize_install_source($source)
# Expands shorthand remote skill names into full GitHub clone URLs while
# leaving local paths and explicit remote URLs unchanged. A file:// URL
# carrying a Windows path is rewritten into the canonical file:///C:/...
# forward-slash form git accepts: backslashes are not valid in a URL, and
# file://C:\... is missing the third slash. Unix file:/// paths and
# network-host file:// URLs pass through unchanged.
# Input: install source string.
# Output: normalized install source string.
sub _normalize_install_source {
    my ( $self, $source ) = @_;
    return $source if !defined $source || $source eq '';
    return $source if -d $source;
    if ( $source =~ m{\Afile://(.*)\z} ) {
        my $path = $1;
        # Only a Windows drive path earns the rewrite: a trailing drive
        # letter after an optional localhost, or a backslash anywhere. A
        # plain file://localhost/... (a Unix local path) passes through
        # unchanged — the drive-letter branch already covers
        # file://localhost/C:/..., so a bare localhost branch would only
        # rewrite paths it has no business touching.
        if ( $path =~ m{\A(?:localhost)?[\\/]?[A-Za-z]:} || $path =~ m{\\} ) {
            $path =~ s{\Alocalhost}{}i;
            $path =~ s{\\}{/}g;
            $path =~ s{\A/+}{};
            return "file:///$path";
        }
        return $source;
    }
    return $source if $source =~ m{\A[A-Za-z][A-Za-z0-9+.-]*://};
    return $source if $source =~ /\Agit@/;
    return "https://github.com/$source"
      if $source =~ /\A[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+(?:\.git)?\z/;
    return "https://github.com/manif3station/$source"
      if $source =~ /\A[A-Za-z0-9_.-]+\z/;
    return $source;
}

# _root_ddfile_has_sources($ddfile)
# Reports whether one root ddfile has at least one non-comment skill source.
# Input: root ddfile path.
# Output: boolean true when an installable source exists.
sub _root_ddfile_has_sources {
    my ( $self, $ddfile ) = @_;
    return scalar $self->_dependency_file_lines($ddfile) ? 1 : 0;
}

# _register_root_ddfile_source($source)
# Appends one explicit skill install source to the home root ddfile unless the
# same non-comment source is already present.
# Input: source string exactly as supplied to d2 skills install.
# Output: hash ref with ddfile path and boolean registered status, or an error hash.
sub _register_root_ddfile_source {
    my ( $self, $source ) = @_;
    return { error => 'Missing skill source' } if !$source;

    my $home_root = $self->{paths}->home_runtime_root;
    $self->{paths}->ensure_dir($home_root);
    my $ddfile = File::Spec->catfile( $home_root, 'ddfile' );
    my $existing = '';
    if ( -f $ddfile ) {
        open my $read_fh, '<', $ddfile or return { error => "Unable to read root ddfile $ddfile: $!" };
        local $/;
        $existing = join q{}, <$read_fh>;
        close $read_fh;
        for my $line ( split /\n/, $existing ) {
            $line =~ s/^\s+|\s+$//g;
            next if $line eq '' || $line =~ /\A#/;
            return {
                success    => 1,
                ddfile     => $ddfile,
                registered => 0,
            } if $line eq $source;
        }
    }

    open my $append_fh, '>>', $ddfile or return { error => "Unable to update root ddfile $ddfile: $!" };
    print {$append_fh} "\n" if length($existing) && $existing !~ /\n\z/;
    print {$append_fh} "$source\n";
    close $append_fh;
    $self->{paths}->secure_file_permissions($ddfile);

    return {
        success    => 1,
        ddfile     => $ddfile,
        registered => 1,
    };
}

# _unregister_root_ddfile_source($repo_name)
# Removes root-ddfile skill source entries that resolve to one repo name after
# an uninstall while preserving comments, unrelated entries, and line order.
# Input: installed skill repo name string.
# Output: hash ref with ddfile path and removed-entry count, or an error hash.
sub _unregister_root_ddfile_source {
    my ( $self, $repo_name ) = @_;
    return { error => 'Missing repo name' } if !$repo_name;

    my $home_root = $self->{paths}->home_runtime_root;
    my $ddfile = File::Spec->catfile( $home_root, 'ddfile' );
    return {
        success => 1,
        ddfile  => $ddfile,
        removed => 0,
    } if !-f $ddfile;

    open my $read_fh, '<', $ddfile or return { error => "Unable to read root ddfile $ddfile: $!" };
    local $/;
    my $existing = join q{}, <$read_fh>;
    close $read_fh;

    my @kept;
    my $removed = 0;
    for my $line ( split /\n/, $existing, -1 ) {
        if ( $line =~ /\A\s*#/ || $line =~ /\A\s*\z/ ) {
            push @kept, $line;
            next;
        }
        if ( $self->_ddfile_source_matches_repo_name( $line, $repo_name ) ) {
            $removed++;
            next;
        }
        push @kept, $line;
    }

    if ($removed) {
        while ( @kept && $kept[-1] eq '' ) {
            pop @kept;
        }
        my $rewritten = @kept ? join( "\n", @kept ) . "\n" : q{};
        open my $write_fh, '>', $ddfile or return { error => "Unable to update root ddfile $ddfile: $!" };
        print {$write_fh} $rewritten;
        close $write_fh;
        $self->{paths}->secure_file_permissions($ddfile) if $rewritten ne q{};
    }

    return {
        success => 1,
        ddfile  => $ddfile,
        removed => $removed,
    };
}

# _ddfile_source_matches_repo_name($source, $repo_name)
# Reports whether one explicit root-ddfile source line resolves to one repo
# name using the same repo-name extraction rules as install.
# Input: source line string and installed repo name string.
# Output: boolean true when the source resolves to the same repo name.
sub _ddfile_source_matches_repo_name {
    my ( $self, $source, $repo_name ) = @_;
    return 0 if !defined $source || !defined $repo_name;
    $source =~ s/^\s+|\s+$//g;
    return 0 if $source eq q{} || $source =~ /\A#/;
    my $resolved = _extract_repo_name($source);
    return 0 if !defined $resolved;
    return $resolved eq $repo_name ? 1 : 0;
}

# _register_home_gitignore_skill($repo_name)
# Adds one installed skill directory to the home runtime .gitignore when that
# ignore file already exists.
# Input: installed skill repository name.
# Output: hash ref describing the .gitignore path and whether a new entry was
# appended, or a success skip hash when no home .gitignore exists.
sub _register_home_gitignore_skill {
    my ( $self, $repo_name ) = @_;
    return { error => 'Missing repo name' } if !$repo_name;

    my $home_root = $self->{paths}->home_runtime_root;
    my @gitignore_candidates = (
        File::Spec->catfile( $home_root, '.gitignore' ),
        File::Spec->catfile( $home_root, '.gitiignore' ),
    );
    my ($gitignore) = grep { -f $_ } @gitignore_candidates;
    return { success => 1, skipped => 1 } if !$gitignore;

    my $entry = "skills/$repo_name/";
    my $existing = '';
    open my $read_fh, '<', $gitignore or return { error => "Unable to read home gitignore $gitignore: $!" };
    {
        local $/;
        $existing = join q{}, <$read_fh>;
    }
    close $read_fh or return { error => "Unable to close home gitignore $gitignore: $!" };
    for my $line ( split /\n/, $existing ) {
        $line =~ s/^\s+|\s+$//g;
        next if $line eq '' || $line =~ /\A#/;
        return {
            success    => 1,
            gitignore  => $gitignore,
            registered => 0,
        } if $line eq $entry;
    }

    open my $append_fh, '>>', $gitignore or return { error => "Unable to update home gitignore $gitignore: $!" };
    print {$append_fh} "\n" if length($existing) && $existing !~ /\n\z/;
    print {$append_fh} "$entry\n";
    close $append_fh or return { error => "Unable to close home gitignore $gitignore: $!" };
    $self->{paths}->secure_file_permissions($gitignore);

    return {
        success    => 1,
        gitignore  => $gitignore,
        registered => 1,
    };
}

# _sync_local_skill_source($source_path, $target_path)
# Copies one validated local skill checkout into the isolated installed skill
# root, using rsync when available and a Perl tree copy otherwise.
# Input: absolute source path and absolute target path.
# Output: success hash ref or error hash ref.
sub _sync_local_skill_source {
    my ( $self, $source_path, $target_path ) = @_;
    return { error => 'Missing local skill source path' } if !$source_path;
    return { error => 'Missing local skill target path' } if !$target_path;

    if ( $self->_rsync_available ) {
        my ( $stdout, $stderr, $exit ) = capture {
            system( 'rsync', '-a', '--delete', $source_path . '/', $target_path );
        };
        return { success => 1 } if $exit == 0;
        return { error => "Failed to sync local skill source $source_path: $stderr" };
    }

    return $self->_copy_tree( $source_path, $target_path );
}

# _rsync_available()
# Reports whether the external rsync binary is available for local skill sync.
# Input: none.
# Output: boolean true when rsync can be executed from PATH, false otherwise.
sub _rsync_available {
    my ($self) = @_;
    return command_in_path('rsync') ? 1 : 0;
}

# _copy_tree($source_path, $target_path)
# Recursively copies one source directory tree into a fresh target directory
# while preserving executable modes needed by installed skill commands.
# Input: absolute source path and absolute target path.
# Output: success hash ref or error hash ref.
sub _copy_tree {
    my ( $self, $source_path, $target_path ) = @_;
    eval {
        make_path($target_path);
        find(
            {
                no_chdir => 1,
                wanted   => sub {
                    my $path = $File::Find::name;
                    return if $path eq $source_path;
                    my $relative = File::Spec->abs2rel( $path, $source_path );
                    my $target = File::Spec->catfile( $target_path, $relative );
                    if ( -d $path ) {
                        make_path($target);
                        chmod( ( stat($path) )[2] & 07777, $target );
                        return;
                    }
                    copy( $path, $target ) or die "Unable to copy $path to $target: $!";
                    chmod( ( stat($path) )[2] & 07777, $target );
                },
            },
            $source_path,
        );
        1;
    } or do {
        my $error = $@ || 'Unknown local skill copy failure';
        return { error => "Failed to sync local skill source $source_path without rsync: $error" };
    };

    return { success => 1 };
}

# _clone_skill_source($clone_source, $target_path, $branch)
# Clones one remote skill checkout, selecting an explicit branch or trying
# master then main in that order, with captured output for clear errors.
# Input: normalized remote source, absolute target path, and optional branch.
# Output: success hash ref or error hash ref.
sub _clone_skill_source {
    my ( $self, $clone_source, $target_path, $branch ) = @_;
    return { error => 'Missing remote skill source' } if !$clone_source;
    return { error => 'Missing remote skill target path' } if !$target_path;

    my @branches = defined $branch ? ($branch) : qw(master main);
    my @errors;
    for my $idx ( 0 .. $#branches ) {
        my $result = $self->_clone_skill_branch( $clone_source, $target_path, $branches[$idx] );
        return $result if !$result->{error};
        push @errors, $result->{error};

        # A timeout is a transport failure, not a branch miss: the other
        # branch would stall the same way, so the attempt stops here.
        return { error => 'Failed to clone ' . $clone_source . ': ' . join( '; ', @errors ) }
          if $result->{timed_out};
        next if $idx == $#branches;

        my $cleanup = $self->_remove_existing_skill_path($target_path);
        return { error => "Unable to retry skill clone after branch '$branches[$idx]' failed: $cleanup->{error}" }
          if $cleanup->{error};
    }

    return { error => 'Failed to clone ' . $clone_source . ': ' . join( '; ', @errors ) };
}

# _clone_skill_branch($clone_source, $target_path, $branch)
# Clones one remote skill branch with git and preserves stdout/stderr details.
# The clone runs through the streaming runner under the skill install
# timeout, like the dependency steps: a stalled clone is terminated at the
# bound and reported as a timeout, flagged timed_out so the caller does not
# fall through to the other branch - the fallback is for a branch miss, and
# a timeout speaks about the transport, not the branch. The git command is
# resolved through command_in_path_direct first, as the Makefile and
# Python steps resolve theirs: the runner's Windows spawn does not search
# PATHEXT, so a git reachable only through a .cmd or .bat shim would
# otherwise be passed by silently.
# Input: normalized remote source string, absolute target path, and branch name.
# Output: success hash ref or branch-specific error hash ref.
sub _clone_skill_branch {
    my ( $self, $clone_source, $target_path, $branch ) = @_;
    return { error => 'Missing remote skill branch' } if !defined $branch || $branch eq '';

    local $?;    # DD-592: don't expose this subprocess status to the install caller.
    my $git = command_in_path_direct('git') || 'git';
    my $run = $self->_run_streaming_command(
        command    => [ $git, 'clone', '--single-branch', '--branch', $branch, $clone_source, $target_path ],
        banner     => "Cloning skill branch $branch from $clone_source",
        timeout_ms => $self->_skill_install_timeout_ms,
    );
    my ( $stdout, $stderr, $exit, $timed_out ) = @{$run}{qw(stdout stderr exit timed_out)};
    if ($timed_out) {
        return {
            error => "branch '$branch': Timed out cloning skill branch '$branch' from $clone_source after "
              . $self->_skill_install_timeout_ms . "ms",
            timed_out => 1,
        };
    }
    return { success => 1 } if $exit == 0;
    my $message = $stderr || $stdout || 'git clone failed without output';
    chomp $message;
    return { error => "branch '$branch': $message" };
}

# _current_installed_skill_branch($skill_path)
# Reads the current named branch of an existing installed Git checkout before
# reinstall replaces it. Detached HEAD checkouts return undef; git failures are
# surfaced as an error hash instead of silently switching branches.
# Input: installed skill directory path.
# Output: current branch name, undef when there is no named Git branch, or an
# error hash reference.
sub _current_installed_skill_branch {
    my ( $self, $skill_path ) = @_;
    my $git_marker = File::Spec->catfile( $skill_path, '.git' );
    return if !-e $git_marker;

    local $?;    # DD-592: branch probing must not alter the caller's child status.
    my ( $stdout, $stderr, $exit ) = capture {
        system( 'git', '-C', $skill_path, 'rev-parse', '--abbrev-ref', 'HEAD' );
    };
    if ( $exit != 0 ) {
        my $message = $stderr || $stdout || 'git could not report the current branch';
        chomp $message;
        return { error => "Unable to detect current branch for installed skill at $skill_path: $message" };
    }
    chomp $stdout;
    return if $stdout eq '' || $stdout eq 'HEAD';
    return $stdout;
}

# _validate_skill_branch($branch)
# Validates a user-selected Git branch name before an installer can replace
# existing files, using git's authoritative ref-name parser.
# Input: requested branch string.
# Output: success hash reference or clear invalid-branch error hash reference.
sub _validate_skill_branch {
    my ( $self, $branch ) = @_;
    return { error => 'Missing remote skill branch' } if !defined $branch || $branch eq '';
    local $?;    # DD-592: ref validation must not alter the caller's child status.
    my ( $stdout, $stderr, $exit ) = capture {
        system( 'git', 'check-ref-format', '--branch', $branch );
    };
    return { success => 1 } if $exit == 0;
    my $message = $stderr || $stdout || 'git rejected the branch name';
    chomp $message;
    return { error => "Invalid skill branch '$branch': $message" };
}

# _local_checked_out_source($source)
# Detects and validates one direct local checked-out skill repository path.
# Input: install source string.
# Output: normalized absolute source path string or undef when the source is
# not a direct local repository path.
sub _local_checked_out_source {
    my ( $self, $source ) = @_;
    return if !$source;
    return if $source =~ m{\A[A-Za-z][A-Za-z0-9+.-]*://};
    return if !_strict_directory($source);

    my $local_source = realpath($source);
    return { error => "Local skill source '$source' is missing a .git directory" }
      if !-d File::Spec->catdir( $local_source, '.git' );
    return { error => "Local skill source '$source' is missing a .env file with VERSION" }
      if !$self->_local_skill_has_version($local_source);
    return $local_source;
}

# _local_skill_has_version($skill_path)
# Checks whether one direct local checked-out skill source carries a
# qualification .env file with a VERSION assignment.
# Input: local skill source directory path.
# Output: boolean true when .env exists and contains VERSION=..., false
# otherwise.
sub _local_skill_has_version {
    my ( $self, $skill_path ) = @_;
    my $env_file = File::Spec->catfile( $skill_path, '.env' );
    return 0 if !-f $env_file;
    open my $fh, '<', $env_file or die "Unable to read $env_file: $!";
    local $/;
    my $content = <$fh>;
    close $fh;
    return $content =~ /^VERSION\s*=\s*\S+/m ? 1 : 0;
}

# _remove_existing_skill_path($skill_path)
# Removes one previously installed skill path so install can act as reinstall.
# Input: absolute installed skill root path.
# Output: success hash reference.
sub _remove_existing_skill_path {
    my ( $self, $skill_path ) = @_;
    return { success => 1 } if !-e $skill_path;
    my $error;
    remove_tree( $skill_path, { error => \$error } );
    if ( @{$error} ) {
        return { error => "Failed to replace existing skill at $skill_path: " . $self->_remove_tree_error_text($error) };
    }
    return { success => 1 };
}

# _remove_tree_error_text($errors)
# Formats File::Path::remove_tree structured error entries into a stable
# readable message instead of Perl hash stringification.
# Input: array reference of remove_tree error entries.
# Output: single-line error summary string.
sub _remove_tree_error_text {
    my ( $self, $errors ) = @_;
    return 'unknown remove_tree failure' if ref($errors) ne 'ARRAY' || !@{$errors};
    my @parts;
    for my $entry ( @{$errors} ) {
        if ( ref($entry) eq 'HASH' ) {
            for my $path ( sort keys %{$entry} ) {
                my $message = defined $entry->{$path} && $entry->{$path} ne '' ? $entry->{$path} : 'unknown error';
                push @parts, "$path: $message";
            }
            next;
        }
        push @parts, "$entry";
    }
    return join( ', ', @parts ) || 'unknown remove_tree failure';
}

# _install_to_skills_root($source, $skills_root)
# Installs one skill source into a specific skills root so manifest-driven
# installs can target either the active DD-OOP-LAYER or a nested local skills tree.
# Input: install source string and absolute target skills root directory path.
# Output: success hash ref including repo name, install path, and metadata, or an error hash.
sub _install_to_skills_root {
    my ( $self, $source, $skills_root ) = @_;
    return { error => 'Missing skill source' } if !$source;
    return { error => 'Missing skills root' } if !$skills_root;

    my $local_source = $self->_local_checked_out_source($source);
    return $local_source if ref($local_source) eq 'HASH';
    my $clone_source = $local_source ? $source : $self->_normalize_install_source($source);
    my $repo_name = $local_source ? basename($local_source) : _extract_repo_name($clone_source);
    return { error => "Unable to extract repo name from $source" } if !$repo_name;
    return {
        error => "Refusing to install skill outside skills root: '$source' resolves to the unsafe skill name '$repo_name'"
    } if !_is_safe_skill_name($repo_name);
    return { error => 'The -b/--branch option applies only to remote Git skill sources' }
      if $local_source && defined $self->{clone_branch};
    if ( defined $self->{clone_branch} ) {
        my $branch_check = $self->_validate_skill_branch( $self->{clone_branch} );
        return $branch_check if $branch_check->{error};
    }

    $self->{paths}->ensure_dir($skills_root);
    my $skill_path = File::Spec->catdir( $skills_root, $repo_name );
    return {
        error => "Refusing to install skill outside skills root: '$skill_path' does not resolve inside '$skills_root'"
    } if !$self->_install_path_contained( $skill_path, $skills_root );
    my $had_existing = -e $skill_path ? 1 : 0;
    my $version_before = $self->_skill_env_version($skill_path);
    my $clone_branch = $self->{clone_branch};
    if ( !$local_source && $had_existing && !defined $clone_branch ) {
        my $current_branch = $self->_current_installed_skill_branch($skill_path);
        return $current_branch if ref($current_branch) eq 'HASH';
        $clone_branch = $current_branch if defined $current_branch;
    }
    my $remove = $self->_remove_existing_skill_path($skill_path);
    return $remove if $remove->{error};

    if ($local_source) {
        $self->_progress_emit(
            {
                task_id => 'fetch_source',
                status  => 'running',
                label   => "Fetch skill source from $local_source",
            }
        );
        my $sync = $self->_sync_local_skill_source( $local_source, $skill_path );
        if ( $sync->{error} ) {
            remove_tree($skill_path) if -d $skill_path;
            $self->_progress_emit( { task_id => 'fetch_source', status => 'failed' } );
            return $sync;
        }
        $self->_progress_emit(
            {
                task_id => 'fetch_source',
                status  => 'done',
                label   => "Fetch skill source from $local_source",
            }
        );
    }
    else {
        $self->_progress_emit(
            {
                task_id => 'fetch_source',
                status  => 'running',
                label   => "Fetch skill source from $clone_source",
            }
        );
        my $clone = $self->_clone_skill_source( $clone_source, $skill_path, $clone_branch );
        if ( $clone->{error} ) {
            remove_tree($skill_path) if -d $skill_path;
            $self->_progress_emit( { task_id => 'fetch_source', status => 'failed' } );
            return $clone;
        }
        $self->_progress_emit(
            {
                task_id => 'fetch_source',
                status  => 'done',
                label   => "Fetch skill source from $clone_source",
            }
        );
    }

    $self->_progress_emit( { task_id => 'prepare_layout', status => 'running' } );
    $self->_prepare_skill_layout($skill_path);
    $self->_progress_emit( { task_id => 'prepare_layout', status => 'done' } );
    $self->_progress_emit(
        {
            add_tasks => $self->dependency_progress_tasks_for_skill_path($skill_path),
        }
    );
    my $dependency = $self->_install_skill_dependencies($skill_path);
    return $dependency if $dependency->{error};
    my $version_after = $self->_skill_env_version($skill_path);
    my $install_status = $self->_install_version_status( $version_before, $version_after, $had_existing );

    return {
        success        => 1,
        source         => $source,
        repo_name      => $repo_name,
        path           => $skill_path,
        version_before => $version_before,
        version_after  => $version_after,
        status         => $install_status,
        changed        => $install_status eq 'updated' || $install_status eq 'installed' ? 1 : 0,
        message        => "Skill '$repo_name' installed successfully",
        metadata       => $self->_skill_metadata( $repo_name, $skill_path ),
    };
}

# _skill_env_version($skill_path)
# Reads VERSION from a skill .env file when it exists.
# Input: absolute skill root directory path.
# Output: version string or undef when no VERSION entry exists.
sub _skill_env_version {
    my ( $self, $skill_path ) = @_;
    my $env_file = File::Spec->catfile( $skill_path, '.env' );
    return undef if !-f $env_file;
    open my $fh, '<', $env_file or die "Unable to read $env_file: $!";
    while ( my $line = <$fh> ) {
        chomp $line;
        next if $line =~ /\A\s*(?:#|\z)/;
        if ( $line =~ /\A\s*VERSION\s*=\s*(.*?)\s*\z/ ) {
            my $version = $1;
            $version =~ s/\A['"]//;
            $version =~ s/['"]\z//;
            close $fh;
            return $version;
        }
    }
    close $fh;
    return undef;
}

# _install_version_status($before, $after, $had_existing)
# Classifies one install result from the before and after .env VERSION values
# plus whether the skill existed before this run started.
# Input: optional version strings and a boolean that reports whether an earlier
# installed skill tree existed before reinstall or update work began.
# Output: installed, updated, no update, or unknown.
sub _install_version_status {
    my ( $self, $before, $after, $had_existing ) = @_;
    return 'installed' if !defined $before && defined $after;
    return 'installed' if !$had_existing;
    return 'updated'   if defined $before && defined $after && $before ne $after;
    return 'no update' if defined $before && defined $after;
    return 'unknown';
}

# _prepare_skill_layout($skill_path)
# Ensures the isolated skill directory tree exists under one skill root.
# Input: absolute skill root directory path.
# Output: true value.
sub _prepare_skill_layout {
    my ( $self, $skill_path ) = @_;
    for my $dir (
        File::Spec->catdir( $skill_path, 'cli' ),
        File::Spec->catdir( $skill_path, 'config' ),
        File::Spec->catdir( $skill_path, 'config', 'docker' ),
        File::Spec->catdir( $skill_path, 'state' ),
        File::Spec->catdir( $skill_path, 'logs' ),
        File::Spec->catdir( $skill_path, 'local' ),
    ) {
        make_path($dir) if !-d $dir;
        $self->{paths}->secure_dir_permissions($dir);
    }

    my $config_file = File::Spec->catfile( $skill_path, 'config', 'config.json' );
    if ( !-f $config_file ) {
        open my $fh, '>', $config_file or die "Unable to write $config_file: $!";
        print {$fh} "{}\n";
        close $fh;
        $self->{paths}->secure_file_permissions($config_file);
    }
    return 1;
}

# _install_skill_dependencies($skill_path)
# Installs one skill's system and language dependencies in install order, with
# ddfile manifests deferred until last.
# Input: absolute skill root directory path.
# Output: result hash reference with success or error state.
sub _install_skill_dependencies {
    my ( $self, $skill_path ) = @_;
    my %visible_task = map { $_ => 1 } $self->_dependency_progress_task_ids_for_skill_path($skill_path);
    my @steps = (
        [ install_aptfile      => sub { $self->_install_skill_aptfile($skill_path) } ],
        [ install_apkfile      => sub { $self->_install_skill_apkfile($skill_path) } ],
        [ install_dnfile       => sub { $self->_install_skill_dnfile($skill_path) } ],
        [ install_wingetfile   => sub { $self->_install_skill_wingetfile($skill_path) } ],
        [ install_brewfile     => sub { $self->_install_skill_brewfile($skill_path) } ],
        [ install_package_json => sub { $self->_install_skill_package_json($skill_path) } ],
        [ install_requirements_txt => sub { $self->_install_skill_requirements_txt($skill_path) } ],
        [ install_cpanfile     => sub { $self->_install_skill_cpanfile($skill_path) } ],
        [ install_cpanfile_local => sub { $self->_install_skill_cpanfile_local($skill_path) } ],
        [ install_makefile     => sub { $self->_install_skill_makefile($skill_path) } ],
        [ install_dockerfile => sub { $self->_install_skill_dockerfile($skill_path) } ],
        [ install_ddfile       => sub { $self->_install_skill_ddfile($skill_path) } ],
        [ install_ddfile_local => sub { $self->_install_skill_ddfile_local($skill_path) } ],
    );
    my @stdout;
    my @stderr;
    my $ran = 0;
    for my $step (@steps) {
        my ( $task_id, $runner ) = @{$step};
        my $show_progress = $visible_task{$task_id} ? 1 : 0;
        my $running_label = $self->_dependency_progress_label( $task_id, $skill_path );
        $self->_progress_emit( { task_id => $task_id, status => 'running', label => $running_label } ) if $show_progress;
        local $self->{_active_dependency_task_id} = $task_id;
        my $result = $runner->();
        if ( $result->{error} ) {
            $self->_progress_emit(
                {
                    task_id => $task_id,
                    status  => 'failed',
                    label   => $self->_dependency_progress_label( $task_id, $skill_path, result => $result ),
                }
            ) if $show_progress;
            return $result;
        }
        $self->_progress_emit(
            {
                task_id => $task_id,
                status  => 'done',
                label   => $self->_dependency_progress_label( $task_id, $skill_path, result => $result ),
            }
        ) if $show_progress;
        $ran ||= !$result->{skipped};
        push @stdout, $result->{stdout} if defined $result->{stdout} && $result->{stdout} ne '';
        push @stderr, $result->{stderr} if defined $result->{stderr} && $result->{stderr} ne '';
    }

    return { success => 1, skipped => 1 } if !$ran;
    return {
        success => 1,
        stdout  => join( '', @stdout ),
        stderr  => join( '', @stderr ),
    };
}

# _dependency_progress_task_ids_for_skill_path($skill_path)
# Resolves which dependency install tasks should appear in the visible progress
# board for one concrete skill on the current host.
# Input: absolute skill root directory path.
# Output: ordered task id list.
sub _dependency_progress_task_ids_for_skill_path {
    my ( $self, $skill_path ) = @_;
    return () if !defined $skill_path || $skill_path eq '';

    my %cross_platform_file_for = (
        install_package_json     => 'package.json',
        install_requirements_txt => 'requirements.txt',
        install_cpanfile         => 'cpanfile',
        install_cpanfile_local   => 'cpanfile.local',
        install_makefile         => 'Makefile',
        install_dockerfile       => 'dockerfile',
        install_ddfile           => 'ddfile',
        install_ddfile_local     => 'ddfile.local',
    );
    my %system_file_for = (
        install_aptfile    => 'aptfile',
        install_apkfile    => 'apkfile',
        install_dnfile     => 'dnfile',
        install_wingetfile => 'wingetfile',
        install_brewfile   => 'brewfile',
    );
    my %allowed_system = map { $_ => 1 } $self->_host_progress_system_task_ids;
    my @task_ids;
    for my $task ( @{ install_progress_tasks() } ) {
        my $task_id = $task->{id};
        next if $task_id eq 'fetch_source' || $task_id eq 'prepare_layout';
        if ( my $file = $cross_platform_file_for{$task_id} ) {
            push @task_ids, $task_id if -f File::Spec->catfile( $skill_path, $file );
            next;
        }
        push @task_ids, $task_id if $allowed_system{$task_id} && -f File::Spec->catfile( $skill_path, $system_file_for{$task_id} );
    }
    return @task_ids;
}

# _host_progress_system_task_ids()
# Detects which OS-specific dependency manifest types are relevant for the
# current host when building the visible progress board.
# Input: none.
# Output: ordered task id list for host-relevant system package managers.
sub _host_progress_system_task_ids {
    my ($self) = @_;
    my $os = $self->_current_os;
    my $is_alpine = $self->_is_alpine;
    my $is_fedora = $self->_is_fedora;
    my $is_debian_like = $self->_is_debian_like;
    return ('install_wingetfile') if $os eq 'MSWin32';
    return ('install_brewfile')   if $os eq 'darwin';
    return ('install_apkfile')    if $is_alpine;
    return ('install_dnfile')     if $is_fedora;
    return ('install_aptfile')    if $is_debian_like;
    return ();
}

# _dependency_progress_label($task_id, $skill_path, %args)
# Returns one operator-facing progress label for a dependency install task so
# large skill installs show which manifest was detected or skipped.
# Input: task id string, absolute skill root path, and optional result hash
# reference.
# Output: human-readable progress label string.
sub _dependency_progress_label {
    my ( $self, $task_id, $skill_path, %args ) = @_;
    my %files = (
        install_ddfile         => 'ddfile',
        install_ddfile_local   => 'ddfile.local',
        install_aptfile        => 'aptfile',
        install_apkfile        => 'apkfile',
        install_dnfile         => 'dnfile',
        install_wingetfile     => 'wingetfile',
        install_brewfile       => 'brewfile',
        install_package_json   => 'package.json',
        install_requirements_txt => 'requirements.txt',
        install_cpanfile       => 'cpanfile',
        install_cpanfile_local => 'cpanfile.local',
        install_makefile       => 'Makefile',
        install_dockerfile     => 'dockerfile',
    );
    my %labels = (
        install_ddfile         => 'Install ddfile dependencies',
        install_ddfile_local   => 'Install ddfile.local dependencies',
        install_aptfile        => 'Install aptfile dependencies',
        install_apkfile        => 'Install apkfile dependencies',
        install_dnfile         => 'Install dnfile dependencies',
        install_wingetfile     => 'Install wingetfile dependencies',
        install_brewfile       => 'Install brewfile dependencies',
        install_package_json   => 'Install package.json dependencies',
        install_requirements_txt => 'Install requirements.txt dependencies',
        install_cpanfile       => 'Install cpanfile dependencies',
        install_cpanfile_local => 'Install cpanfile.local dependencies',
        install_makefile       => 'Install Makefile dependencies',
        install_dockerfile     => 'Install dockerfile dependencies',
    );
    my $label = $labels{$task_id};
    $label = $task_id if !defined $label;
    my $file  = $files{$task_id} || return $label;
    my $path  = File::Spec->catfile( $skill_path, $file );
    my $result = $args{result};

    if ( ref($result) eq 'HASH' && $result->{skipped} ) {
        return "$label (skipped: $result->{skip_reason})"
          if defined $result->{skip_reason} && $result->{skip_reason} ne '';
        return "$label (skipped: no dependency installs needed)" if -f $path;
        return "$label (skipped: $file not present)";
    }
    if ( ref($result) eq 'HASH' && defined $result->{error} && $result->{error} ne '' ) {
        my $error = $self->_progress_error_text( $result->{error} );
        return "$label from $path (error: $error)" if -f $path;
        return "$label (error: $error)";
    }
    return "$label from $path" if -f $path;
    return $label;
}

# _progress_error_text($error)
# Compacts one install error into a single visible task-board line.
# Input: raw error string from one dependency or source install step.
# Output: single-line error summary string.
sub _progress_error_text {
    my ( $self, $error ) = @_;
    return 'unknown failure' if !defined $error || $error eq '';
    $error =~ s/\s+/ /g;
    $error =~ s/\A\s+//;
    $error =~ s/\s+\z//;
    return $error;
}

# _progress_emit($event)
# Sends one skill-install progress event to the optional progress callback.
# Input: event hash reference.
# Output: true value.
sub _progress_emit {
    my ( $self, $event ) = @_;
    my $progress = $self->{progress};
    return 1 if !$progress || ref($progress) ne 'CODE';
    $progress->($event);
    return 1;
}

# _active_dependency_task_id()
# Returns the dependency-task id currently being executed so lower-level
# helpers can stream detail lines into the visible progress board.
# Input: none.
# Output: task id string or undef.
sub _active_dependency_task_id {
    my ($self) = @_;
    return $self->{_active_dependency_task_id};
}

# _progress_detail_line($line, %args)
# Streams one compact detail line into the active dependency task.
# Input: raw text line plus optional explicit task_id.
# Output: true value.
sub _progress_detail_line {
    my ( $self, $line, %args ) = @_;
    my $task_id = $args{task_id} || $self->_active_dependency_task_id || return 1;
    return 1 if !defined $line;
    $line =~ s/\r//g;
    $line =~ s/\s+\z//;
    return 1 if $line eq '';
    return $self->_progress_emit(
        {
            task_id     => $task_id,
            detail_line => $line,
        }
    );
}

# _run_streaming_command(%args)
# Runs one external dependency command while streaming a rolling output
# snapshot into the active progress task and collecting the full transcript.
# Input: command array reference plus optional cwd, banner line, and
# timeout_ms (milliseconds; omitted or zero means unbounded, preserving prior
# behavior for callers that do not opt in).
# Output: hash reference with stdout, stderr, and exit fields.
sub _run_streaming_command {
    my ( $self, %args ) = @_;

    # DD-597: waitpid below reads $? into this sub's own return value, but
    # without this guard the raw $? from that reap stays set in the caller's
    # process after this sub returns.
    local $?;
    my $command = $args{command} || die "Missing command for streaming execution\n";
    die "Streaming command must be an array reference\n" if ref($command) ne 'ARRAY' || !@{$command};
    my $cwd = $args{cwd};
    my $banner = $args{banner};
    my $env = $args{env};
    die "Streaming command env must be a hash reference\n" if defined $env && ref($env) ne 'HASH';
    my $timeout_ms = $args{timeout_ms} || 0;
    $self->_progress_detail_line($banner) if defined $banner && $banner ne '';

    my $stdout_handle;
    my $stderr_handle = gensym;
    my $stdin_handle  = gensym;
    my $pid;
    my $stdout = '';
    my $stderr = '';
    my %target_for;

    # On Windows the drain resolves the child pipes with
    # Win32API::File::GetOsFHandle, and that call cannot resolve the pipes
    # open3 creates: the drain returns 0 and the select fallback reads
    # nothing (Windows select cannot see pipes), so the child's output
    # arrives empty even though the child runs and exits 0. Create the
    # pipes here instead, exactly as t/1009 proves the drain with, keeping
    # the read ends for the drain. The child is connected to them by
    # _spawn_streaming_child, not by open3: open3's DO_SPAWN path never
    # connects the child to the pipes (R211), so the dup form is gone.
    # The three ends the child needs are made inheritable first: a pipe
    # end Perl creates is not inherited by a spawned child, so without
    # this the child runs and exits 0 with its output reaching nothing,
    # which is the empty drain 231 showed. Only those three ends are
    # flagged; the read ends and the stdin write end stay non-inheritable,
    # so the child cannot hold them open and the read ends still see end
    # of file when the child exits. Off Windows open3 keeps creating the
    # pipes, as before.
    my ( $stdout_write, $stderr_write, $stdin_read, $stdin_write );
    if ( $^O eq 'MSWin32' ) {
        pipe( $stdout_handle, $stdout_write )
          or die "Cannot pipe streaming stdout: $!\n";
        pipe( $stderr_handle, $stderr_write )
          or die "Cannot pipe streaming stderr: $!\n";
        pipe( $stdin_read, $stdin_write )
          or die "Cannot pipe streaming stdin: $!\n";
        # R212: the pipes are in the CRT default text mode, and the
        # :crlf layer is carried onto the child's handles by the fdopen
        # redirect, so the child's \n is translated and the drain returns
        # an extra trailing newline (232). Set the streaming pipe handles
        # to binary with binmode :raw, following the R131 precedent in
        # Platform.pm: binmode sets the fd to binary at the CRT level, so
        # the child's output passes through byte-exact.
        for my $pipe_handle (
            $stdout_handle, $stdout_write,
            $stderr_handle, $stderr_write,
            $stdin_read,    $stdin_write,
        ) {
            binmode $pipe_handle, ':raw';
        }
        for my $child_end ( $stdin_read, $stdout_write, $stderr_write ) {
            $self->_make_stream_handle_inheritable($child_end)
              or die "Cannot make a streaming pipe inheritable by the child\n";
        }
    }

    my $launcher = sub {
        local @ENV{ keys %{$env} } = values %{$env} if $env;
        if ( $^O eq 'MSWin32' ) {
            $pid = $self->_spawn_streaming_child(
                $stdin_read,  $stdin_write,
                $stdout_handle, $stdout_write,
                $stderr_handle, $stderr_write,
                $command,
            );
        }
        else {
            $pid = open3( $stdin_handle, $stdout_handle, $stderr_handle, @{$command} );
        }
    };

    if ( defined $cwd && $cwd ne '' ) {
        my $orig = current_working_directory();
        chdir $cwd or die "Unable to chdir to $cwd for command launch: $!";
        my $ok = eval { $launcher->(); 1 };
        my $error = $@;
        chdir $orig or die "Unable to chdir back to $orig after command launch: $!";
        die $error if !$ok;
    }
    else {
        $launcher->();
    }

    if ( $^O eq 'MSWin32' ) {
        close $stdin_read;
        close $stdin_write;
    }
    else {
        close $stdin_handle;
    }

    # The child inherited the write ends through the spawn above, so
    # close this process's copies now: while any write end stays open the
    # read ends never see end of file and the drain polls until the
    # deadline. On other platforms these are undef and nothing closes.
    close $stdout_write if defined $stdout_write;
    close $stderr_write if defined $stderr_write;
    %target_for = (
        fileno($stdout_handle) => \$stdout,
        fileno($stderr_handle) => \$stderr,
    );

    my $selector = IO::Select->new();
    $selector->add($stdout_handle);
    $selector->add($stderr_handle);

    my $timed_out = 0;
    my $read_loop = sub {
        # On Windows IO::Select only works for real sockets, so can_read over
        # the open3 pipes returns at once with nothing ready and the child's
        # output is silently lost. Drain both pipes with PeekNamedPipe there
        # instead; the select loop below stays for every other platform.
        my $drained = 0;
        if ( $^O eq 'MSWin32' ) {
            # The Windows drain polls, so it can enforce the timeout itself:
            # alarm delivery is deferred while this process is blocked in
            # select on Strawberry Perl, so the deadline is the mechanism
            # that actually ends a hung child on time there.
            my $deadline = $timeout_ms ? Time::HiRes::time() + $timeout_ms / 1000 : undef;
            $drained = $self->_drain_child_streams_windows(
                $stdout_handle,
                $stderr_handle,
                sub {
                    my ( $is_stdout, $chunk ) = @_;
                    my $slot = $is_stdout ? \$stdout : \$stderr;
                    ${$slot} .= $chunk;
                    for my $line ( split /\n/, $chunk ) {
                        $self->_progress_detail_line($line);
                    }
                },
                $deadline,
            );
        }
        if ( !$drained ) {
            while ( my @ready = $selector->can_read ) {
                for my $handle (@ready) {
                    my $chunk_ref = $self->_drain_ready_handle( $selector, $handle ) or next;
                    my $chunk = ${$chunk_ref};
                    ${ $target_for{ fileno($handle) } } .= $chunk;
                    for my $line ( split /\n/, $chunk ) {
                        $self->_progress_detail_line($line);
                    }
                }
            }
        }
        if ( $^O eq 'MSWin32' ) {
            # The child was spawned through GoRoutine, and waitpid cannot
            # see a GoRoutine child on Windows, so collect its exit code
            # with wait_process, which also releases the kept handle.
            # Report it through $? as a wait status, so the return below
            # reads it the same way waitpid leaves it on other platforms.
            require Developer::Dashboard::GoRoutine;
            my $code = Developer::Dashboard::GoRoutine::wait_process($pid);
            $? = $code << 8;
        }
        else {
            waitpid $pid, 0;
        }
    };

    if ($timeout_ms) {
        local $SIG{ALRM} = sub { die "__STREAMING_COMMAND_TIMEOUT__\n" };
        alarm( int( ( $timeout_ms + 999 ) / 1000 ) );
        my $ok = eval { $read_loop->(); 1 };
        alarm(0);
        if ( !$ok ) {
            die $@ if $@ !~ /__STREAMING_COMMAND_TIMEOUT__/;
            $self->_terminate_streaming_command($pid);
            $timed_out = 1;
        }
    }
    else {
        $read_loop->();
    }

    return {
        stdout    => $stdout,
        stderr    => $stderr,
        exit      => $timed_out ? -1 : $? >> 8,
        timed_out => $timed_out,
    };
}

# _make_stream_handle_inheritable($fh)
# Marks one pipe handle inheritable by a spawned child on Windows, so a
# child spawned with the parent's standard handles redirected onto it
# actually receives it. A pipe end Perl creates is not inherited by a
# spawned child, which is why the R211 drain came back empty: the child
# ran and exited 0 while its output reached nothing. The flag is set on
# the real Win32 HANDLE behind the filehandle, taken from GetOsFHandle,
# with SetHandleInformation from kernel32. Input: one pipe filehandle.
# Output: true when the handle is now inheritable, false when the Windows
# primitive was unavailable or the call failed, in which case the caller
# fails loudly instead of silently returning empty output.
sub _make_stream_handle_inheritable {
    my ( $self, $fh ) = @_;
    return 0 if !defined $fh || !defined fileno($fh);
    my $made = eval {
        require Win32API::File;
        require Win32::API;
        my $handle = Win32API::File::GetOsFHandle($fh);
        die "Could not resolve a Win32 HANDLE for a streaming pipe\n" if !defined $handle;
        my $set = Win32::API->new( 'kernel32', 'SetHandleInformation', 'QII', 'I' );
        die "Could not import SetHandleInformation from kernel32\n" if !defined $set;
        $set->Call( $handle, 1, 1 ) ? 1 : 0;
    };
    return 0 if !$made;
    return 1;
}

# _windows_command_line($command)
# Builds one Windows command line string from an argv array reference,
# with the standard MSVC quoting rules, exactly as GoRoutine's
# dd_windows_command_line does in C: an argument is quoted when it is
# empty or contains a space, tab, newline, vertical tab or double quote;
# a backslash before a double quote is doubled with the quote escaped,
# and trailing backslashes inside quotes are doubled before the closing
# quote. Input: command array reference. Output: command line string.
sub _windows_command_line {
    my ( $self, $command ) = @_;
    my @parts;
    for my $arg ( @{$command} ) {
        my $quote = $arg eq '' || $arg =~ /[ \t\n\v"]/;
        my $out = '';
        $out .= '"' if $quote;
        my $slashes = 0;
        for my $ch ( split //, $arg ) {
            if ( $ch eq '\\' ) {
                $slashes++;
                next;
            }
            if ( $ch eq '"' ) {
                $out .= '\\' x ( $slashes * 2 );
                $out .= '\\"';
                $slashes = 0;
                next;
            }
            $out .= '\\' x $slashes;
            $slashes = 0;
            $out .= $ch;
        }
        if ($quote) {
            $out .= '\\' x ( $slashes * 2 );
            $out .= '"';
        }
        else {
            $out .= '\\' x $slashes;
        }
        push @parts, $out;
    }
    return join( ' ', @parts );
}

# _spawn_streaming_child($stdin_read, $stdin_write, $stdout_handle, $stdout_write, $stderr_handle, $stderr_write, $command)
# Spawns one streaming child on Windows with its standard handles connected
# to the given CRT-backed pipe ends, with Win32::API CreateProcessA (R214).
# The fdopen redirect plus GoRoutine spawn (R211) connects the child through
# the parent's standard handles, and the child CRT creates new fds for the
# inherited HANDLEs defaulting to O_TEXT, so the child's output gains an
# extra trailing newline (R213 Group 3, 232 and 233). CreateProcessA hands
# the raw pipe HANDLEs to the child directly in STARTUPINFO with
# STARTF_USESTDHANDLES, with no parent standard handle redirect, so the
# child side is the only side that touches the pipes. The handles were made
# inheritable by the caller, and bInheritHandles is true. The child is
# registered with GoRoutine _keep_spawn_handle so the GoRoutine wait and
# termination API works, and the PROCESS_INFORMATION handles are closed
# after registering. No binmode is set here: the R212 parent-side binmode
# is proven not to reach the child's fds. Input: the six pipe ends and the
# command array reference. Output: child process id integer. The caller
# closes its own copies of the pipe ends after the spawn, exactly as for
# open3, and collects the child with GoRoutine wait_process, because
# waitpid cannot see a GoRoutine child on Windows.
sub _spawn_streaming_child {
    my ( $self, $stdin_read, $stdin_write, $stdout_handle, $stdout_write,
        $stderr_handle, $stderr_write, $command ) = @_;

    # Resolve the raw Win32 HANDLEs for the three child ends. The caller
    # made them inheritable already, so CreateProcessA with
    # bInheritHandles true duplicates them into the child.
    require Win32API::File;
    require Win32::API;
    my $h_in = Win32API::File::GetOsFHandle($stdin_read);
    die "Could not resolve a Win32 HANDLE for streaming stdin\n" if !defined $h_in;
    my $h_out = Win32API::File::GetOsFHandle($stdout_write);
    die "Could not resolve a Win32 HANDLE for streaming stdout\n" if !defined $h_out;
    my $h_err = Win32API::File::GetOsFHandle($stderr_write);
    die "Could not resolve a Win32 HANDLE for streaming stderr\n" if !defined $h_err;

    my $cmdline = $self->_windows_command_line($command);

    # Build the STARTUPINFO struct with the raw pipe HANDLEs, and a blank
    # PROCESS_INFORMATION struct for CreateProcessA to fill. The handle
    # fields are the last three pointer-sized fields of STARTUPINFO, so
    # their offsets depend on the pointer size: 64-bit packs them at 80,
    # 88 and 96 in a 104-byte struct, 32-bit at 56, 60 and 64 in a
    # 68-byte struct.
    my $ptrsize = $Config::Config{ptrsize} || 8;
    my ( $startup, $procinfo );
    if ( $ptrsize == 8 ) {
        $startup = pack( 'L x4 Q Q Q L L L L L L L L S S x4 Q Q Q Q',
            104, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x100, 0, 0, 0,
            $h_in, $h_out, $h_err );
        $procinfo = "\0" x 24;
    }
    else {
        $startup = pack( 'L L L L L L L L L L L L S S L L L L',
            68, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x100, 0, 0, 0,
            $h_in, $h_out, $h_err );
        $procinfo = "\0" x 16;
    }

    my $create = Win32::API->new( 'kernel32', 'CreateProcessA', 'PPPPIIPPPP', 'I' );
    die "Could not import CreateProcessA from kernel32\n" if !defined $create;
    my $close = Win32::API->new( 'kernel32', 'CloseHandle', 'P', 'I' );
    die "Could not import CloseHandle from kernel32\n" if !defined $close;

    # CREATE_NO_WINDOW (0x08000000), matching GoRoutine's spawn: the
    # child runs with no console window, and the parent's current
    # directory is inherited (the caller chdirs before the spawn).
    my $ok = $create->Call( 0, $cmdline, 0, 0, 1, 0x08000000,
        0, 0, $startup, $procinfo );
    if ( !$ok ) {
        my $get_error = Win32::API->new( 'kernel32', 'GetLastError', '', 'I' );
        my $code = defined $get_error ? $get_error->Call() : 0;
        die "Cannot spawn a streaming command with CreateProcessA (Windows error $code)\n";
    }

    # Read the child pid and the two handles out of PROCESS_INFORMATION,
    # register the child with GoRoutine so the wait and termination API
    # works, then close the PROCESS_INFORMATION handles: GoRoutine keeps
    # its own handle opened by pid, so these are duplicates.
    my ( $h_process, $h_thread, $pid );
    if ( $ptrsize == 8 ) {
        ( $h_process, $h_thread, $pid ) = unpack( 'Q Q L L', $procinfo );
    }
    else {
        ( $h_process, $h_thread, $pid ) = unpack( 'L L L L', $procinfo );
    }
    die "CreateProcessA returned no child process id\n" if !$pid;
    require Developer::Dashboard::GoRoutine;
    Developer::Dashboard::GoRoutine::_keep_spawn_handle($pid);
    $close->Call($h_process);
    $close->Call($h_thread);
    return $pid;
}

# _terminate_streaming_command($pid)
# Terminates a timed-out _run_streaming_command child with a bounded
# TERM-then-KILL sequence, matching this project's established
# CollectorRunner::_terminate_command_process discipline. A GoRoutine
# child is terminated and collected through the GoRoutine API instead:
# waitpid cannot see a GoRoutine child on Windows, so the kill and wait
# below would leave it running and unreaped there.
# Input: direct command child pid integer.
# Output: true value after bounded TERM/KILL cleanup or a no-op skip.
sub _terminate_streaming_command {
    my ( $self, $pid ) = @_;
    return 1 if !defined $pid || $pid !~ /^\d+$/ || $pid < 1;

    my $is_goroutine = eval {
        require Developer::Dashboard::GoRoutine;
        Developer::Dashboard::GoRoutine::is_spawn_child($pid) ? 1 : 0;
    };
    if ($is_goroutine) {
        Developer::Dashboard::GoRoutine::terminate_process( $pid, 'TERM' );
        my $reaped = 0;
        for ( 1 .. 20 ) {
            if ( Developer::Dashboard::GoRoutine::process_exited($pid) ) {
                $reaped = 1;
                last;
            }
            select( undef, undef, undef, 0.01 );
        }
        if ( !$reaped ) {
            Developer::Dashboard::GoRoutine::terminate_process( $pid, 'KILL' );
        }
        # Collect it here: on a timeout the read loop's reap is skipped
        # when the alarm fires, so this is the single collection. The
        # exit code is discarded, the caller reports a timeout instead.
        # A child already collected elsewhere makes wait_process fail,
        # which is not an error here, so ignore it.
        eval { Developer::Dashboard::GoRoutine::wait_process($pid); 1 };
        return 1;
    }

    kill 'TERM', $pid;
    my $reaped = 0;
    for ( 1 .. 20 ) {
        my $waited = waitpid( $pid, 1 );
        if ( $waited == $pid || $waited == -1 ) {
            $reaped = 1;
            last;
        }
        select( undef, undef, undef, 0.01 );
    }
    if ( !$reaped ) {
        kill 'KILL', $pid;
        waitpid( $pid, 0 );
    }
    return 1;
}

# _skill_install_root($skill_path)
# Returns the owning skills root directory for one installed skill.
# Input: absolute installed skill root directory path.
# Output: absolute parent skills root directory path.
sub _skill_install_root {
    my ( $self, $skill_path ) = @_;
    my ( $vol, $dir ) = File::Spec->splitpath($skill_path);
    $dir =~ s{[\\/]\z}{};
    return $vol . $dir;
}

# _skill_apt_packages($skill_path)
# Reads one skill aptfile into a trimmed package list, ignoring blank lines and comments.
# Input: absolute skill root directory path.
# Output: ordered list of apt package name strings.
sub _skill_apt_packages {
    my ( $self, $skill_path ) = @_;
    my $aptfile = File::Spec->catfile( $skill_path, 'aptfile' );
    return () if !-f $aptfile;
    open my $fh, '<', $aptfile or die "Unable to read $aptfile: $!";
    my @packages;
    while ( my $line = <$fh> ) {
        chomp $line;
        $line =~ s/^\s+//;
        $line =~ s/\s+$//;
        next if $line eq '';
        next if $line =~ /^#/;
        push @packages, $line;
    }
    close $fh;
    return @packages;
}

# _packages_missing($is_installed, @packages)
# Filters one ordered package list down to packages that are not installed yet.
# Input: code reference that receives one package name and returns an installed
# boolean, followed by ordered package names.
# Output: ordered list of package names that still need installation.
sub _packages_missing {
    my ( $self, $is_installed, @packages ) = @_;
    my @missing;
    for my $package (@packages) {
        push @missing, $package if !$is_installed->($package);
    }
    return @missing;
}

# _dependency_file_lines($file)
# Reads one dependency manifest into a trimmed ordered entry list.
# Input: absolute dependency file path.
# Output: ordered list of non-empty non-comment entry strings.
sub _dependency_file_lines {
    my ( $self, $file ) = @_;
    return () if !defined $file || !-f $file;
    open my $fh, '<', $file or die "Unable to read $file: $!";
    my @entries;
    while ( my $line = <$fh> ) {
        chomp $line;
        $line =~ s/^\s+//;
        $line =~ s/\s+$//;
        next if $line eq '';
        next if $line =~ /^#/;
        push @entries, $line;
    }
    close $fh;
    return @entries;
}

# _current_os()
# Resolves the active operating system for dependency policy checks.
# Input: none.
# Output: short operating system string such as linux or darwin.
sub _current_os {
    my $os = $ENV{DD_TEST_OS} || $^O;
    return $os;
}

# _is_debian_like()
# Detects whether aptfile processing should run on the current host.
# Input: none.
# Output: boolean true when the host is Debian-like.
sub _is_debian_like {
    my ($self) = @_;
    return 1 if $ENV{DD_TEST_DEBIAN_LIKE};
    return 0 if defined $ENV{DD_TEST_DEBIAN_LIKE} && $ENV{DD_TEST_DEBIAN_LIKE} eq '0';
    return 0 if $self->_is_alpine;
    return 0 if $self->_current_os ne 'linux';
    return 0 + !!-f '/etc/debian_version';
}

# _is_alpine()
# Detects whether apkfile processing should run on the current host.
# Input: none.
# Output: boolean true when the host is Alpine Linux.
sub _is_alpine {
    my ($self) = @_;
    return 1 if $ENV{DD_TEST_ALPINE};
    return 0 if defined $ENV{DD_TEST_ALPINE} && $ENV{DD_TEST_ALPINE} eq '0';
    return 0 if $self->_current_os ne 'linux';
    return 0 + !!-f '/etc/alpine-release';
}

# _is_fedora()
# Detects whether dnfile processing should run on the current host.
# Input: none.
# Output: boolean true when the host is Fedora Linux.
sub _is_fedora {
    my ($self) = @_;
    return 1 if $ENV{DD_TEST_FEDORA};
    return 0 if defined $ENV{DD_TEST_FEDORA} && $ENV{DD_TEST_FEDORA} eq '0';
    return 0 if $self->_current_os ne 'linux';
    return 0 + !!-f '/etc/fedora-release';
}

# _is_windows()
# Detects whether wingetfile processing should run on the current host.
# Input: none.
# Output: boolean true when the host is Windows.
sub _is_windows {
    my ($self) = @_;
    return $self->_current_os eq 'MSWin32' ? 1 : 0;
}

# _apt_package_is_installed($package)
# Checks whether one Debian-family package is already installed.
# Input: package name string from one skill aptfile.
# Output: boolean true when the package is already installed.
sub _apt_package_is_installed {
    my ( $self, $package ) = @_;
    # A QUERY MUST NOT DECIDE ITS CALLER'S EXIT STATUS (DD-592, same shape as
    # DD-585/589/590/591). Neither this sub nor Capture::Tiny explicitly reads
    # $?, but system() mutates the GLOBAL $? as an unavoidable side effect
    # regardless of what the capture block returns - confirmed with a
    # standalone repro before this fix.
    local $?;
    my ( $stdout, undef, $exit ) = capture {
        system( 'dpkg-query', '-W', '--showformat=${Status}', '--', $package );
    };
    return 0 if $exit != 0;
    return $stdout =~ /install ok installed/ ? 1 : 0;
}

# _apk_package_is_installed($package)
# Checks whether one Alpine package is already installed.
# Input: package name string from one skill apkfile.
# Output: boolean true when the package is already installed.
sub _apk_package_is_installed {
    my ( $self, $package ) = @_;
    local $?;    # DD-592: see _apt_package_is_installed for why this is needed
    my ( undef, undef, $exit ) = capture {
        system( 'apk', 'info', '-e', $package );
    };
    return $exit == 0 ? 1 : 0;
}

# _dnf_package_is_installed($package)
# Checks whether one Fedora package is already installed.
# Input: package name string from one skill dnfile.
# Output: boolean true when the package is already installed.
sub _dnf_package_is_installed {
    my ( $self, $package ) = @_;
    local $?;    # DD-592: see _apt_package_is_installed for why this is needed
    my ( undef, undef, $exit ) = capture {
        system( 'rpm', '-q', '--quiet', $package );
    };
    return $exit == 0 ? 1 : 0;
}

# _shared_perl_root()
# Returns the shared Perl dependency install root used by skills.
# Input: none.
# Output: absolute directory path string.
sub _shared_perl_root {
    my ($self) = @_;
    return File::Spec->catdir( $self->{paths}->home, 'perl5' );
}

# _skill_local_perl_root($skill_path)
# Returns the skill-local Perl dependency install root for cpanfile.local.
# Input: absolute skill root directory path.
# Output: absolute directory path string.
sub _skill_local_perl_root {
    my ( $self, $skill_path ) = @_;
    return File::Spec->catdir( $skill_path, 'perl5' );
}

# _ensure_perl_root($root)
# Creates and secures one Perl dependency install root.
# Input: absolute target directory path.
# Output: same absolute target directory path.
sub _ensure_perl_root {
    my ( $self, $root ) = @_;
    make_path($root) if !-d $root;
    $self->{paths}->secure_dir_permissions($root);
    return $root;
}

# _install_skill_ddfile($skill_path)
# Installs dependent skills listed in ddfile while skipping already-installed
# or in-flight dependencies to avoid recursion loops.
# Input: absolute skill root directory path.
# Output: result hash reference with success or error state.
sub _install_skill_ddfile {
    my ( $self, $skill_path ) = @_;
    return $self->_install_skill_dependency_manifest( $skill_path, 'ddfile' );
}

# _install_skill_ddfile_local($skill_path)
# Installs dependent skills listed in ddfile.local into the owning skill's
# private skills/ directory, separate from the runtime-wide skill inventory.
# Input: absolute skill root directory path.
# Output: result hash reference with success or error state.
sub _install_skill_ddfile_local {
    my ( $self, $skill_path ) = @_;
    return $self->_install_skill_dependency_manifest( $skill_path, 'ddfile.local' );
}

# _install_skill_dependency_manifest($skill_path, $manifest_name)
# Installs ddfile dependencies into the runtime skills root and ddfile.local
# dependencies into the owning skill's private skills/ directory.
# Input: absolute skill root directory path and manifest filename.
# Output: result hash reference with success or error state.
sub _install_skill_dependency_manifest {
    my ( $self, $skill_path, $manifest_name ) = @_;
    my $manifest = File::Spec->catfile( $skill_path, $manifest_name );
    my @skills = $self->_dependency_file_lines($manifest);
    return { success => 1, skipped => 1 } if !@skills;

    return $self->_install_skill_nested_dependency_manifest( $skill_path, $manifest, @skills )
      if $manifest_name eq 'ddfile.local';

    my $skills_root = $self->_skill_install_root($skill_path);
    my %seen = map { $_ => 1 } grep { $_ ne '' } split /:/, ( $ENV{DEVELOPER_DASHBOARD_INSTALL_STACK} || '' );
    my $repo_name = basename($skill_path);
    $seen{$repo_name} = 1;

    my @stdout;
    my @stderr;
    for my $dependency (@skills) {
        next if $seen{$dependency};
        next if $self->get_skill_path( $dependency, include_disabled => 1 );
        my $install_stack = join ':', sort keys %{{ %seen, $dependency => 1 }};
        my ( $step_stdout, $step_stderr, $exit ) = do {
            local $ENV{DEVELOPER_DASHBOARD_INSTALL_STACK} = $install_stack;
            local $ENV{DEVELOPER_DASHBOARD_DEPENDENCY_MANIFEST} = $manifest_name;
            local $ENV{DEVELOPER_DASHBOARD_SKIP_SKILL_REGISTRY} = 1;
            my $cwd = current_working_directory();
            my ( $stdout, $stderr, $status );
            eval {
                chdir $skills_root or die "Unable to chdir to $skills_root for $manifest_name dependency install: $!";
                ( $stdout, $stderr, $status ) = capture {
                    system( 'd2', 'skills', 'install', $dependency );
                };
                chdir $cwd or die "Unable to chdir back to $cwd after $manifest_name dependency install: $!";
                1;
            };
            my $eval_error = $@;
            if ($eval_error) {
                chdir $cwd if current_working_directory() ne $cwd;
                die $eval_error;
            }
            ( $stdout, $stderr, $status );
        };
        return {
            error => "Failed to install dependent skills for $skill_path via $manifest_name: $step_stderr",
        } if $exit != 0;
        push @stdout, $step_stdout if $step_stdout ne '';
        push @stderr, $step_stderr if $step_stderr ne '';
    }

    return { success => 1, skipped => 1 } if !@stdout && !@stderr;
    return {
        success => 1,
        stdout  => join( '', @stdout ),
        stderr  => join( '', @stderr ),
    };
}

# _install_skill_nested_dependency_manifest($skill_path, $manifest, @sources)
# Installs ddfile.local sources into the owning skill's private skills/ tree.
# Input: installed skill root, manifest path, and ordered dependency sources.
# Output: success hash reference or an explicit installation error.
sub _install_skill_nested_dependency_manifest {
    my ( $self, $skill_path, $manifest, @sources ) = @_;
    my $skills_root = File::Spec->catdir( $skill_path, 'skills' );
    my $owner_root = $self->_skill_install_root($skill_path);
    return { error => "Refusing to use an owning skill outside its skills root: '$skill_path'" }
      if !$self->_install_path_contained( $skill_path, $owner_root );
    return { error => "Refusing to use a symlinked skill-local skills root: '$skills_root'" }
      if -l $skills_root;
    $self->{paths}->ensure_dir($skills_root);
    return { error => "Refusing to use a skill-local skills root outside its owner: '$skills_root'" }
      if !$self->_install_path_contained( $skills_root, $skill_path );
    my %seen = map { $_ => 1 } grep { $_ ne '' } split /:/, ( $ENV{DEVELOPER_DASHBOARD_INSTALL_STACK} || '' );
    my $owner_name = basename($skill_path);
    $seen{$owner_name} = 1;
    my $installed = 0;

    for my $source (@sources) {
        my $normalized_source = $self->_normalize_install_source($source);
        my $repo_name = _extract_repo_name($normalized_source);
        return { error => "Unable to extract dependency skill name from $source in $manifest" }
          if !_is_safe_skill_name($repo_name);
        next if $seen{$repo_name};

        my $target = File::Spec->catdir( $skills_root, $repo_name );
        if ( -e $target ) {
            return { error => "Refusing to use dependency skill outside its owning skill: '$target'" }
              if !$self->_install_path_contained( $target, $skills_root );
            next;
        }

        my $install_stack = join ':', sort keys %{{ %seen, $repo_name => 1 }};
        my $result;
        {
            local $ENV{DEVELOPER_DASHBOARD_INSTALL_STACK} = $install_stack;
            local $ENV{DEVELOPER_DASHBOARD_SKIP_SKILL_REGISTRY} = 1;
            $result = $self->_install_to_skills_root( $source, $skills_root );
        }
        return $result if $result->{error};
        $seen{$repo_name} = 1;
        $installed++;
    }

    return {
        success    => 1,
        skipped    => $installed ? 0 : 1,
        manifest   => $manifest,
        skills_root => $skills_root,
    };
}

# _cmd_protected_argument($argument)
# Protects one argv element from cmd.exe on Windows. npx is a .cmd shim
# there, so Perl hands the command line to cmd.exe, which strips "^" and
# treats "<", ">", "&" and "|" as operators: an npm range such as "^1.2.3"
# would lose its caret and ">=1.0" would become a redirection. Wrapping the
# element in double quotes keeps it literal. Every other platform passes
# the element through untouched.
# Input: one argv element string.
# Output: the element, double-quoted on Windows when it carries a cmd.exe
# metacharacter and is not already quoted.
sub _cmd_protected_argument {
    my ($argument) = @_;
    return $argument if $^O ne 'MSWin32';
    return $argument if !defined $argument || $argument =~ /"/;
    return $argument if $argument !~ /[\^&|<>%()]/;
    return qq{"$argument"};
}

# _install_skill_package_json($skill_path)
# Installs Node dependencies declared by package.json into the dashboard home
# node_modules directory by running npx-wrapped npm inside a private staging
# workspace and then merging the resulting dependency tree into HOME/node_modules.
# Input: absolute skill root directory path.
# Output: result hash reference with success or error state.
sub _install_skill_package_json {
    my ( $self, $skill_path ) = @_;
    my $package_json = File::Spec->catfile( $skill_path, 'package.json' );
    return { success => 1, skipped => 1 } if !-f $package_json;
    my @specs = $self->_package_json_dependency_specs($package_json);
    return { success => 1, skipped => 1 } if !@specs;

    die "Unable to chdir to " . $self->{paths}->home . " for package.json dependency install: No such file or directory\n"
      if !-d $self->{paths}->home;
    my $workspace_parent = File::Spec->catdir( $self->{paths}->home_runtime_root, 'cache', 'node-package-installs' );
    my $target_root = File::Spec->catdir( $self->{paths}->home, 'node_modules' );
    make_path($workspace_parent) if !-d $workspace_parent;
    make_path($target_root) if !-d $target_root;
    my $workspace = tempdir( 'npm-install-XXXXXX', DIR => $workspace_parent, CLEANUP => 1 );
    my $workspace_package_json = File::Spec->catfile( $workspace, 'package.json' );
    open my $workspace_fh, '>', $workspace_package_json or die "Unable to write $workspace_package_json: $!";
    print {$workspace_fh} encode_json(
        {
            name    => 'developer-dashboard-skill-runtime',
            version => '1.0.0',
            private => JSON::XS::true(),
        }
    );
    close $workspace_fh;

    my $run = $self->_run_streaming_command(
        command    => [ 'npx', '--yes', 'npm', 'install', map { _cmd_protected_argument($_) } @specs ],
        cwd        => $workspace,
        banner     => "Installing Node dependencies for " . basename($skill_path) . " from $package_json: " . join( ' ', @specs ),
        timeout_ms => $self->_skill_install_timeout_ms,
    );
    my ( $npm_stdout, $npm_stderr, $npm_exit, $npm_timed_out ) = @{$run}{qw(stdout stderr exit timed_out)};
    return {
        error => "Timed out installing skill Node dependencies for $skill_path after " . $self->_skill_install_timeout_ms . "ms",
    } if $npm_timed_out;
    return {
        error => "Failed to install skill Node dependencies for $skill_path: $npm_stderr",
    } if $npm_exit != 0;

    my $workspace_modules = File::Spec->catdir( $workspace, 'node_modules' );
    my ( $copy_stdout, $copy_stderr, $copy_exit ) = ( '', '', 0 );
    if ( -d $workspace_modules ) {
        my $copy_error = eval {
            $self->_copy_tree_contents( $workspace_modules, $target_root );
            1;
        } ? '' : "$@";
        $copy_error =~ s/\s+\z//;
        return {
            error => "Failed to merge skill Node dependencies into $target_root for $skill_path: $copy_error",
        } if $copy_error ne '';
    }

    return {
        success => 1,
        stdout  => $npm_stdout . $copy_stdout,
        stderr  => $npm_stderr . $copy_stderr,
    };
}

# _skill_venv_python_path($skill_path)
# Resolves the interpreter path a skill's own local/venv would carry, whether
# or not it exists yet (DD-824).
# Input: absolute skill root directory path.
# Output: venv python interpreter path string.
sub _skill_venv_python_path {
    my ( $self, $skill_path ) = @_;
    my $venv_dir = File::Spec->catdir( $skill_path, 'local', 'venv' );
    return $self->_is_windows
      ? File::Spec->catfile( $venv_dir, 'Scripts', 'python.exe' )
      : File::Spec->catfile( $venv_dir, 'bin',     'python' );
}

# _install_skill_requirements_txt($skill_path)
# Installs Python dependencies declared by requirements.txt into the skill's
# own local/venv (DD-824), creating that venv first if it does not already
# exist - the same per-skill isolation boundary Node dependencies already
# have via local/. Falls back to today's global-python --user behavior if
# venv creation fails, so a skill still gets its dependencies rather than
# silently getting none.
# Input: absolute skill root directory path.
# Output: result hash reference with success or error state.
sub _install_skill_requirements_txt {
    my ( $self, $skill_path ) = @_;
    my $requirements = File::Spec->catfile( $skill_path, 'requirements.txt' );
    return { success => 1, skipped => 1 } if !-f $requirements;

    my $venv_python = $self->_skill_venv_python_path($skill_path);
    if ( !-f $venv_python ) {
        my $venv_dir = File::Spec->catdir( $skill_path, 'local', 'venv' );
        my $venv_run = $self->_run_streaming_command(
            command    => [ $self->_python_dependency_command, '-m', 'venv', $venv_dir ],
            cwd        => $skill_path,
            banner     => "Creating Python venv for " . basename($skill_path) . " at $venv_dir",
            timeout_ms => $self->_skill_install_timeout_ms,
        );
        # A venv creation failure is not fatal - fall back to the global
        # python/--user path below rather than leaving the skill with no
        # dependencies installed at all.
    }

    my $pip_python = -f $venv_python ? $venv_python : $self->_python_dependency_command;
    my @install_argv = -f $venv_python
      ? ( $pip_python, '-m', 'pip', 'install', '--requirement', $requirements )
      : ( $pip_python, '-m', 'pip', 'install', '--user', '--requirement', $requirements );

    my $run = $self->_run_streaming_command(
        command    => \@install_argv,
        cwd        => $skill_path,
        banner     => "Installing Python dependencies for " . basename($skill_path) . " from $requirements",
        timeout_ms => $self->_skill_install_timeout_ms,
    );
    my ( $stdout, $stderr, $exit, $timed_out ) = @{$run}{qw(stdout stderr exit timed_out)};
    return {
        error => "Timed out installing skill Python dependencies for $skill_path after " . $self->_skill_install_timeout_ms . "ms",
    } if $timed_out;
    return {
        error => "Failed to install skill Python dependencies for $skill_path: $stderr",
    } if $exit != 0;

    return {
        success => 1,
        stdout  => $stdout,
        stderr  => $stderr,
    };
}

# _python_dependency_command()
# Resolves the preferred Python executable for requirements.txt installs.
# Input: none.
# Output: executable path or command name string.
sub _python_dependency_command {
    return command_in_path_direct('python') || command_in_path_direct('python3') || 'python';
}

# _skill_install_timeout_ms()
# Returns the bound applied to skill dependency installs (package.json,
# requirements.txt and the Makefile step, each invocation bounded
# separately) and to the skill clone step, matching the
# env-override-with-default pattern this codebase
# already uses for other numeric tunables (e.g.
# RuntimeManager::_collector_restart_limit). Installs legitimately take
# longer than a typical action command, so the default is generous compared
# to ActionRunner's 30s convention.
# Input: none.
# Output: positive integer milliseconds.
sub _skill_install_timeout_ms {
    my $value = $ENV{DEVELOPER_DASHBOARD_SKILL_INSTALL_TIMEOUT_MS};
    return $value if defined $value && $value =~ /^\d+$/ && $value > 0;
    return 300_000;
}

# _package_json_dependency_specs($package_json)
# Extracts one deterministic dependency install list from package.json without
# asking npm to treat the skill checkout itself as an installable package.
# Input: absolute package.json path.
# Output: ordered list of npm install spec strings.
sub _package_json_dependency_specs {
    my ( $self, $package_json ) = @_;
    return () if !defined $package_json || !-f $package_json;

    open my $fh, '<', $package_json or die "Unable to read $package_json: $!";
    local $/;
    my $content = <$fh>;
    close $fh;

    my $decoded = eval { decode_json($content) };
    die "Unable to parse $package_json: $@" if !$decoded;

    my @specs;
    for my $section ( qw(dependencies devDependencies optionalDependencies peerDependencies) ) {
        my $entries = $decoded->{$section};
        next if ref($entries) ne 'HASH';
        for my $name ( sort keys %{$entries} ) {
            # DD-606: a dependency NAME starting with '-' is never a real npm
            # package name, but it IS a shape npm's own CLI parser accepts as
            # a flag when it appears as a bare argv element - list-form exec
            # avoids shell injection, but does nothing to stop npm itself from
            # reinterpreting an argv element that looks like "--registry" as
            # a flag rather than a package spec. Reject loudly here, before
            # any such name can reach the npm install argv, rather than
            # silently skip it and leave the operator guessing why an install
            # came up short.
            die "Refusing to install dependency '$name' from $package_json: dependency names starting with '-' are never real npm package names and would be misread as an npm CLI flag\n"
              if $name =~ /\A-/;
            my $version = $entries->{$name};
            push @specs, defined $version && $version ne '' ? "$name\@$version" : $name;
        }
    }

    return @specs;
}

# _copy_tree_contents($source_root, $target_root)
# Recursively copies the contents of one directory tree into another without
# relying on external shell utilities.
# Input: absolute source directory path and absolute target directory path.
# Output: true value after the copy succeeds, or dies on the first copy error.
sub _copy_tree_contents {
    my ( $self, $source_root, $target_root ) = @_;
    die "Missing source tree for copy\n" if !defined $source_root || $source_root eq '';
    die "Missing target tree for copy\n" if !defined $target_root || $target_root eq '';
    die "Source tree $source_root does not exist\n" if !-d $source_root;

    make_path($target_root) if !-d $target_root;

    find(
        {
            no_chdir => 1,
            wanted   => sub {
                my $source = $File::Find::name;
                return if $source eq $source_root;

                my $relative = File::Spec->abs2rel( $source, $source_root );
                my $target = File::Spec->catfile( $target_root, $relative );

                if ( -d $source ) {
                    make_path($target) if !-d $target;
                    return;
                }
                copy( $source, $target ) or die "Unable to copy $source to $target: $!";
                my $mode = ( stat $source )[2];
                chmod( $mode & 07777, $target );
            },
        },
        $source_root
    );

    return 1;
}

# _install_manifest_file($manifest_path, %args)
# Installs every source listed in one explicit ddfile-style manifest into the
# requested skills root without skipping already-installed targets.
# Input: manifest file path plus manifest_name, skills_root, and operations array reference.
# Output: success hash ref when the manifest is absent or completes, or an error hash.
sub _install_manifest_file {
    my ( $self, $manifest_path, %args ) = @_;
    return { success => 1, skipped => 1 } if !defined $manifest_path || !-f $manifest_path;
    my $manifest_name = $args{manifest_name};
    $manifest_name = basename($manifest_path) if !$manifest_name;
    my $skills_root = $args{skills_root} || return { error => "Missing skills root for $manifest_name" };
    my $operations = $args{operations};
    my @sources = $self->_dependency_file_lines($manifest_path);
    return { success => 1, skipped => 1 } if !@sources;

    my $idx = 0;
    for my $source (@sources) {
        my $task_id = 'install_source_' . $idx;
        $self->_progress_emit( { task_id => $task_id, status => 'running', label => "Install/update $source" } )
          if $args{progress};
        my $result = $self->_install_to_skills_root( $source, $skills_root );
        if ( $result->{error} ) {
            $self->_progress_emit( { task_id => $task_id, status => 'failed', label => "Install/update $source" } )
              if $args{progress};
            return $result;
        }
        push @{$operations}, {
            manifest       => $manifest_name,
            source         => $source,
            repo_name      => $result->{repo_name},
            path           => $result->{path},
            version_before => $result->{version_before},
            version_after  => $result->{version_after},
            status         => $result->{status},
            changed        => $result->{changed},
        } if ref($operations) eq 'ARRAY';
        $self->_progress_emit( { task_id => $task_id, status => 'done', label => $self->_install_result_progress_label($source, $result) } )
          if $args{progress};
        $idx++;
    }

    return { success => 1 };
}

# _install_result_progress_label($source, $result)
# Builds a concise source-level completion label for an install result.
# Input: source string and install result hash reference.
# Output: operator-facing progress label with status and version transition.
sub _install_result_progress_label {
    my ( $self, $source, $result ) = @_;
    my $repo = ref($result) eq 'HASH' && $result->{repo_name} ? $result->{repo_name} : $source;
    my $status = ref($result) eq 'HASH' && $result->{status} ? $result->{status} : 'done';
    my $before = ref($result) eq 'HASH' && defined $result->{version_before} ? $result->{version_before} : '-';
    my $after  = ref($result) eq 'HASH' && defined $result->{version_after}  ? $result->{version_after}  : '-';
    return "$repo $status ($before -> $after)";
}

# _install_skill_aptfile($skill_path)
# Installs aptfile packages on Debian-like hosts after printing the requested
# package list.
# Input: absolute skill root directory path.
# Output: result hash reference with success or error state.
sub _install_skill_aptfile {
    my ( $self, $skill_path ) = @_;
    my @apt_packages = $self->_skill_apt_packages($skill_path);
    return { success => 1, skipped => 1 } if !@apt_packages || !$self->_is_debian_like;
    my @missing_packages = $self->_packages_missing(
        sub { $self->_apt_package_is_installed( $_[0] ) },
        @apt_packages
    );
    return {
        success     => 1,
        skipped     => 1,
        skip_reason => 'all aptfile packages already installed',
    } if !@missing_packages;

    my $aptfile = File::Spec->catfile( $skill_path, 'aptfile' );
    my @runner_prefix = $self->_skill_package_runner_prefix;
    my $run = $self->_run_streaming_command(
        command => [ @runner_prefix, 'apt-get', 'install', '-y', @missing_packages ],
        banner  => "Installing apt packages for " . basename($skill_path) . " from $aptfile: " . join( ' ', @missing_packages ),
    );
    return {
        error => "Failed to install skill apt dependencies for $skill_path: $run->{stderr}",
    } if $run->{exit} != 0;

    return {
        success => 1,
        stdout  => $run->{stdout},
        stderr  => $run->{stderr},
    };
}

# _install_skill_apkfile($skill_path)
# Installs apkfile packages on Alpine hosts after printing the requested
# package list.
# Input: absolute skill root directory path.
# Output: result hash reference with success or error state.
sub _install_skill_apkfile {
    my ( $self, $skill_path ) = @_;
    my $apkfile = File::Spec->catfile( $skill_path, 'apkfile' );
    my @packages = $self->_dependency_file_lines($apkfile);
    return { success => 1, skipped => 1 } if !@packages || !$self->_is_alpine;
    my @missing_packages = $self->_packages_missing(
        sub { $self->_apk_package_is_installed( $_[0] ) },
        @packages
    );
    return {
        success     => 1,
        skipped     => 1,
        skip_reason => 'all apkfile packages already installed',
    } if !@missing_packages;

    my @runner_prefix = $self->_skill_package_runner_prefix;
    my $run = $self->_run_streaming_command(
        command => [ @runner_prefix, 'apk', 'add', '--no-cache', @missing_packages ],
        banner  => "Installing apk packages for " . basename($skill_path) . " from $apkfile: " . join( ' ', @missing_packages ),
    );
    return {
        error => "Failed to install skill apk dependencies for $skill_path: $run->{stderr}",
    } if $run->{exit} != 0;

    return {
        success => 1,
        stdout  => $run->{stdout},
        stderr  => $run->{stderr},
    };
}

# _install_skill_dnfile($skill_path)
# Installs dnfile packages on Fedora hosts after printing the requested
# package list.
# Input: absolute skill root directory path.
# Output: result hash reference with success or error state.
sub _install_skill_dnfile {
    my ( $self, $skill_path ) = @_;
    my $dnfile = File::Spec->catfile( $skill_path, 'dnfile' );
    my @packages = $self->_dependency_file_lines($dnfile);
    return { success => 1, skipped => 1 } if !@packages || !$self->_is_fedora;
    my @missing_packages = $self->_packages_missing(
        sub { $self->_dnf_package_is_installed( $_[0] ) },
        @packages
    );
    return {
        success     => 1,
        skipped     => 1,
        skip_reason => 'all dnfile packages already installed',
    } if !@missing_packages;

    my @runner_prefix = $self->_skill_package_runner_prefix;
    my $run = $self->_run_streaming_command(
        command => [ @runner_prefix, 'dnf', 'install', '-y', @missing_packages ],
        banner  => "Installing dnf packages for " . basename($skill_path) . " from $dnfile: " . join( ' ', @missing_packages ),
    );
    return {
        error => "Failed to install skill dnf dependencies for $skill_path: $run->{stderr}",
    } if $run->{exit} != 0;

    return {
        success => 1,
        stdout  => $run->{stdout},
        stderr  => $run->{stderr},
    };
}

# _install_skill_wingetfile($skill_path)
# Installs wingetfile packages on Windows hosts after printing the requested
# package list.
# Input: absolute skill root directory path.
# Output: result hash reference with success or error state.
sub _install_skill_wingetfile {
    my ( $self, $skill_path ) = @_;
    my $wingetfile = File::Spec->catfile( $skill_path, 'wingetfile' );
    my @packages = $self->_dependency_file_lines($wingetfile);
    return { success => 1, skipped => 1 } if !@packages || !$self->_is_windows;

    my @stdout;
    my @stderr;
    for my $package (@packages) {
        my $run = $self->_run_streaming_command(
            command => [
                'winget', 'install',
                '--id', $package,
                '--exact',
                '--accept-package-agreements',
                '--accept-source-agreements',
                '--disable-interactivity',
            ],
            banner => "Installing winget packages for " . basename($skill_path) . " from $wingetfile: $package",
        );
        return {
            error => "Failed to install skill winget dependencies for $skill_path: $run->{stderr}",
        } if $run->{exit} != 0;
        push @stdout, $run->{stdout} if $run->{stdout} ne '';
        push @stderr, $run->{stderr} if $run->{stderr} ne '';
    }

    return {
        success => 1,
        stdout  => join( '', @stdout ),
        stderr  => join( '', @stderr ),
    };
}

# _skill_package_runner_prefix()
# Returns the command prefix used for privileged package-manager installs.
# Input: none.
# Output: list containing 'sudo' for non-root users, or an empty list for root.
sub _skill_package_runner_prefix {
    my ($self) = @_;
    return () if $self->_effective_uid == 0;
    return ('sudo');
}

# _effective_uid()
# Returns the effective uid of this process, in one place so tests can answer
# for both root and non-root regardless of the user running the suite.
# Input: none.
# Output: numeric effective uid.
sub _effective_uid { return $> }

# _install_skill_brewfile($skill_path)
# Installs brewfile packages on macOS after printing the requested package list.
# Input: absolute skill root directory path.
# Output: result hash reference with success or error state.
sub _install_skill_brewfile {
    my ( $self, $skill_path ) = @_;
    my $brewfile = File::Spec->catfile( $skill_path, 'brewfile' );
    my @packages = $self->_dependency_file_lines($brewfile);
    return { success => 1, skipped => 1 } if !@packages || $self->_current_os ne 'darwin';

    my $run = $self->_run_streaming_command(
        command => [ 'brew', 'install', @packages ],
        banner  => "Installing brew packages for " . basename($skill_path) . " from $brewfile: " . join( ' ', @packages ),
    );
    return {
        error => "Failed to install skill brew dependencies for $skill_path: $run->{stderr}",
    } if $run->{exit} != 0;

    return {
        success => 1,
        stdout  => $run->{stdout},
        stderr  => $run->{stderr},
    };
}

# _install_skill_cpanfile($skill_path)
# Installs shared Perl dependencies from cpanfile into HOME perl5.
# Input: absolute skill root directory path.
# Output: result hash reference with success or error state.
sub _install_skill_cpanfile {
    my ( $self, $skill_path ) = @_;
    my $cpanfile = File::Spec->catfile( $skill_path, 'cpanfile' );
    return { success => 1, skipped => 1 } if !-f $cpanfile;
    my $shared_root = $self->_ensure_perl_root( $self->_shared_perl_root );
    my $run = $self->_run_streaming_command(
        command => [ 'cpanm', '--notest', '-L', $shared_root, '--cpanfile', $cpanfile, '--installdeps', '.' ],
        cwd     => $skill_path,
        env     => $self->_skill_cpanm_env,
        banner  => "Installing Perl dependencies for " . basename($skill_path) . " from $cpanfile",
    );
    my ( $stdout, $stderr, $exit ) = @{$run}{qw(stdout stderr exit)};
    return {
        error => "Failed to install skill dependencies for $skill_path: $stderr",
    } if $exit != 0;

    return {
        success => 1,
        stdout  => $stdout,
        stderr  => $stderr,
    };
}

# _install_skill_cpanfile_local($skill_path)
# Installs skill-local Perl dependencies from cpanfile.local into ./perl5.
# Input: absolute skill root directory path.
# Output: result hash reference with success or error state.
sub _install_skill_cpanfile_local {
    my ( $self, $skill_path ) = @_;
    my $cpanfile_local = File::Spec->catfile( $skill_path, 'cpanfile.local' );
    return { success => 1, skipped => 1 } if !-f $cpanfile_local;
    my $local_root = $self->_ensure_perl_root( $self->_skill_local_perl_root($skill_path) );
    my $run = $self->_run_streaming_command(
        command => [ 'cpanm', '--notest', '-L', $local_root, '--cpanfile', $cpanfile_local, '--installdeps', '.' ],
        cwd     => $skill_path,
        env     => $self->_skill_cpanm_env,
        banner  => "Installing local Perl dependencies for " . basename($skill_path) . " from $cpanfile_local",
    );
    my ( $stdout, $stderr, $exit ) = @{$run}{qw(stdout stderr exit)};
    return {
        error => "Failed to install skill local dependencies for $skill_path: $stderr",
    } if $exit != 0;

    return {
        success => 1,
        stdout  => $stdout,
        stderr  => $stderr,
    };
}

# _skill_cpanm_env()
# Returns the non-interactive CPAN environment required for skill dependency installs.
# Input: none.
# Output: hash reference of environment variables for cpanm child processes.
sub _skill_cpanm_env {
    my ($self) = @_;
    return {
        PERL_MM_USE_DEFAULT           => 1,
        NONINTERACTIVE_TESTING        => 1,
        PERL_CANARY_STABILITY_NOPROMPT => 1,
    };
}

# _install_skill_makefile($skill_path)
# Runs the optional skill Makefile command chain before ddfile processing.
# Input: absolute skill root directory path.
# Output: result hash reference with success or error state.
sub _install_skill_makefile {
    my ( $self, $skill_path ) = @_;
    my $makefile = File::Spec->catfile( $skill_path, 'Makefile' );
    return { success => 1, skipped => 1 } if !-f $makefile;
    my $make = command_in_path_direct('make') || 'make';

    my %targets = map { $_ => 1 } $self->_makefile_targets($makefile);
    my @commands = (
        [],
        ( $self->{skip_tests}
            ? ()
            : $targets{test}
            ? ( ['test'] )
            : $targets{tests}
            ? ( ['tests'] )
            : () ),
        ['install'],
        ( $targets{clean} ? ( ['clean'] ) : () ),
    );

    my ( @stdout, @stderr );
    my $result = eval {
        for my $args (@commands) {
            my $target_name = @{$args} ? join( ' ', @{$args} ) : 'default';
            my $run = $self->_run_streaming_command(
                command    => [ $make, @{$args} ],
                cwd        => $skill_path,
                banner     => "Running make $target_name for " . basename($skill_path) . " from $makefile",
                timeout_ms => $self->_skill_install_timeout_ms,
            );
            my ( $stdout, $stderr, $exit, $timed_out ) = @{$run}{qw(stdout stderr exit timed_out)};
            push @stdout, $stdout if $stdout ne '';
            push @stderr, $stderr if $stderr ne '';
            if ($timed_out) {
                die "Timed out running skill Makefile target '$target_name' for $skill_path after " . $self->_skill_install_timeout_ms . "ms";
            }
            if ( $exit != 0 ) {
                my $target = 'default';
                if (@{$args}) {
                    $target = join( ' ', @{$args} );
                }
                my $detail = $stderr ne '' ? $stderr : $stdout;
                die "Failed to run skill Makefile target '$target' for $skill_path: $detail";
            }
        }
        return {
            success => 1,
            stdout  => join( '', @stdout ),
            stderr  => join( '', @stderr ),
        };
    };
    my $error = $@;
    return { error => $error } if !$result;
    return $result;
}


# _install_skill_dockerfile($skill_path)
# Builds Docker images declared by dockerfile in the skill root.
# Input: absolute skill root directory path.
# Output: result hash reference with success or error state.
sub _install_skill_dockerfile {
    my ( $self, $skill_path ) = @_;
    my $dockerfile = File::Spec->catfile( $skill_path, 'dockerfile' );
    return { success => 1, skipped => 1 } if !-f $dockerfile;

    my $run = $self->_run_streaming_command(
        command => [ 'docker', 'build', '-t', lc(basename($skill_path)), '-f', $dockerfile, $skill_path ],
        cwd     => $skill_path,
        banner  => "Building Docker image for " . basename($skill_path) . " from $dockerfile",
    );
    return {
        error => "Failed to build Docker image for $skill_path: $run->{stderr}",
    } if $run->{exit} != 0;

    return {
        success => 1,
        stdout  => $run->{stdout},
        stderr  => $run->{stderr},
    };
}

# _makefile_targets($makefile)
# Extracts simple top-level target names from one skill Makefile.
# Input: absolute Makefile path.
# Output: list of target name strings.
sub _makefile_targets {
    my ( $self, $makefile ) = @_;
    return () if !defined $makefile || !-f $makefile;
    open my $fh, '<', $makefile or die "Unable to read $makefile: $!";
    my %seen;
    my @targets;
    while ( my $line = <$fh> ) {
        next if $line =~ /^\s/;
        next if $line =~ /^\#/;
        next if $line =~ /^\./;
        next if $line !~ /^([^:=]+)\s*:(?![=])/;
        for my $target ( split /\s+/, $1 ) {
            next if $seen{$target}++;
            push @targets, $target;
        }
    }
    close $fh or die "Unable to close $makefile: $!";
    return @targets;
}

# _skill_metadata($repo_name, $skill_path)
# Summarizes the isolated filesystem and command surface for one installed skill.
# Input: repo name string and absolute skill root directory path.
# Output: metadata hash reference.
sub _skill_metadata {
    my ( $self, $repo_name, $skill_path ) = @_;
    my $cli_root = File::Spec->catdir( $skill_path, 'cli' );
    my @commands = map { $_->{name} } @{ $self->_cli_command_details($skill_path) };

    my $docker_root = File::Spec->catdir( $skill_path, 'config', 'docker' );
    my @docker_services = map { $_->{name} } @{ $self->_docker_service_details($skill_path) };
    my $pages = $self->_page_details($skill_path);
    my $collectors = $self->_collector_details( $repo_name, $skill_path );
    my $indicators_count = 0;
    for my $collector ( @{$collectors} ) {
        $indicators_count++ if $collector->{has_indicator};
    }
    my $enabled = $self->_skill_disabled($skill_path) ? JSON::XS::false() : JSON::XS::true();
    my $has_ddfile = -f File::Spec->catfile( $skill_path, 'ddfile' ) ? JSON::XS::true() : JSON::XS::false();
    my $has_aptfile = -f File::Spec->catfile( $skill_path, 'aptfile' ) ? JSON::XS::true() : JSON::XS::false();
    my $has_apkfile = -f File::Spec->catfile( $skill_path, 'apkfile' ) ? JSON::XS::true() : JSON::XS::false();
    my $has_dnfile = -f File::Spec->catfile( $skill_path, 'dnfile' ) ? JSON::XS::true() : JSON::XS::false();
    my $has_brewfile = -f File::Spec->catfile( $skill_path, 'brewfile' ) ? JSON::XS::true() : JSON::XS::false();
    my $has_makefile = -f File::Spec->catfile( $skill_path, 'Makefile' ) ? JSON::XS::true() : JSON::XS::false();
    my $has_dockerfile = -f File::Spec->catfile( $skill_path, 'dockerfile' ) ? JSON::XS::true() : JSON::XS::false();
    my $has_config = -f File::Spec->catfile( $skill_path, 'config', 'config.json' ) ? JSON::XS::true() : JSON::XS::false();
    my $has_cpanfile = -f File::Spec->catfile( $skill_path, 'cpanfile' ) ? JSON::XS::true() : JSON::XS::false();
    my $has_cpanfile_local = -f File::Spec->catfile( $skill_path, 'cpanfile.local' ) ? JSON::XS::true() : JSON::XS::false();
    my $pages_count = scalar @{ $pages->{entries} };
    my $docker_services_count = scalar @docker_services;
    my $collectors_count = scalar @{$collectors};

    my $metadata = {};
    $metadata->{name} = $repo_name;
    $metadata->{path} = $skill_path;
    $metadata->{cli_commands} = \@commands;
    $metadata->{enabled} = $enabled;
    $metadata->{cli_commands_count} = scalar(@commands);
    $metadata->{pages_count} = $pages_count;
    $metadata->{docker_services_count} = $docker_services_count;
    $metadata->{collectors_count} = $collectors_count;
    $metadata->{indicators_count} = $indicators_count;
    $metadata->{has_ddfile} = $has_ddfile;
    $metadata->{has_aptfile} = $has_aptfile;
    $metadata->{has_apkfile} = $has_apkfile;
    $metadata->{has_dnfile} = $has_dnfile;
    $metadata->{has_brewfile} = $has_brewfile;
    $metadata->{has_makefile} = $has_makefile;
    $metadata->{has_dockerfile} = $has_dockerfile;
    $metadata->{has_config} = $has_config;
    $metadata->{has_cpanfile} = $has_cpanfile;
    $metadata->{has_cpanfile_local} = $has_cpanfile_local;
    $metadata->{config_root} = File::Spec->catdir( $skill_path, 'config' );
    $metadata->{docker_root} = $docker_root;
    $metadata->{docker_services} = \@docker_services;
    $metadata->{state_root} = File::Spec->catdir( $skill_path, 'state' );
    $metadata->{logs_root} = File::Spec->catdir( $skill_path, 'logs' );
    $metadata->{cli_root} = $cli_root;
    $metadata->{local_root} = $self->_skill_local_perl_root($skill_path);
    $metadata->{shared_perl_root} = $self->_shared_perl_root;
    return $metadata;
}

# _skill_usage($repo_name, $skill_path)
# Builds a detailed description of one installed skill for the usage command.
# Input: skill repo name and absolute skill root directory path.
# Output: metadata hash reference with command, page, docker, and collector details.
sub _skill_usage {
    my ( $self, $repo_name, $skill_path ) = @_;
    my $pages = $self->_page_details($skill_path);
    my $docker = $self->_docker_service_details($skill_path);
    my $collectors = $self->_collector_details( $repo_name, $skill_path );
    my $has_ddfile = -f File::Spec->catfile( $skill_path, 'ddfile' ) ? JSON::XS::true() : JSON::XS::false();
    my $has_config = -f File::Spec->catfile( $skill_path, 'config', 'config.json' ) ? JSON::XS::true() : JSON::XS::false();
    my $has_aptfile = -f File::Spec->catfile( $skill_path, 'aptfile' ) ? JSON::XS::true() : JSON::XS::false();
    my $has_apkfile = -f File::Spec->catfile( $skill_path, 'apkfile' ) ? JSON::XS::true() : JSON::XS::false();
    my $has_dnfile = -f File::Spec->catfile( $skill_path, 'dnfile' ) ? JSON::XS::true() : JSON::XS::false();
    my $has_brewfile = -f File::Spec->catfile( $skill_path, 'brewfile' ) ? JSON::XS::true() : JSON::XS::false();
    my $has_makefile = -f File::Spec->catfile( $skill_path, 'Makefile' ) ? JSON::XS::true() : JSON::XS::false();
    my $has_dockerfile = -f File::Spec->catfile( $skill_path, 'dockerfile' ) ? JSON::XS::true() : JSON::XS::false();
    my $has_cpanfile = -f File::Spec->catfile( $skill_path, 'cpanfile' ) ? JSON::XS::true() : JSON::XS::false();
    my $has_cpanfile_local = -f File::Spec->catfile( $skill_path, 'cpanfile.local' ) ? JSON::XS::true() : JSON::XS::false();
    my $usage = { %{ $self->_skill_metadata( $repo_name, $skill_path ) } };
    $usage->{cli} = $self->_cli_command_details($skill_path);
    $usage->{pages} = $pages;
    $usage->{docker} = {};
    $usage->{docker}{root} = File::Spec->catdir( $skill_path, 'config', 'docker' );
    $usage->{docker}{services} = $docker;
    $usage->{config} = {};
    $usage->{config}{root} = File::Spec->catdir( $skill_path, 'config' );
    $usage->{config}{file} = File::Spec->catfile( $skill_path, 'config', 'config.json' );
    $usage->{config}{merged_key} = '_' . $repo_name;
    $usage->{config}{has_ddfile} = $has_ddfile;
    $usage->{config}{has_config} = $has_config;
    $usage->{config}{has_aptfile} = $has_aptfile;
    $usage->{config}{has_apkfile} = $has_apkfile;
    $usage->{config}{has_dnfile} = $has_dnfile;
    $usage->{config}{has_brewfile} = $has_brewfile;
    $usage->{config}{has_makefile} = $has_makefile;
    $usage->{config}{has_dockerfile} = $has_dockerfile;
    $usage->{config}{has_cpanfile} = $has_cpanfile;
    $usage->{config}{has_cpanfile_local} = $has_cpanfile_local;
    $usage->{collectors} = $collectors;
    return $usage;
}

# _cli_command_details($skill_path)
# Enumerates executable skill commands and their hook metadata.
# Input: absolute skill root directory path.
# Output: array reference of command metadata hashes.
sub _cli_command_details {
    my ( $self, $skill_path ) = @_;
    my $cli_root = File::Spec->catdir( $skill_path, 'cli' );
    my @commands;
    if ( -d $cli_root ) {
        opendir( my $dh, $cli_root ) or die "Unable to read $cli_root: $!";
        for my $entry (
            sort grep {
                $_ ne '.' && $_ ne '..'
                  && -f File::Spec->catfile( $cli_root, $_ )
                  && $_ !~ /\.d\z/
            } readdir($dh)
          )
        {
            my $hooks_root = File::Spec->catdir( $cli_root, $entry . '.d' );
            my @hooks = $self->_sorted_files($hooks_root);
            my @hook_paths;
            for my $hook (@hooks) {
                push @hook_paths, File::Spec->catfile( $hooks_root, $hook );
            }
            push @commands, {
                name       => $entry,
                path       => File::Spec->catfile( $cli_root, $entry ),
                hooks_root => $hooks_root,
                has_hooks  => @hooks ? JSON::XS::true() : JSON::XS::false(),
                hook_count => scalar(@hooks),
                hooks      => \@hook_paths,
            };
        }
        closedir($dh);
    }
    return \@commands;
}

# _page_details($skill_path)
# Enumerates bookmark and nav pages shipped by one skill.
# Input: absolute skill root directory path.
# Output: hash reference with page and nav entry arrays.
sub _page_details {
    my ( $self, $skill_path ) = @_;
    my $dashboards_root = File::Spec->catdir( $skill_path, 'dashboards' );
    my @entries;
    if ( -d $dashboards_root ) {
        opendir( my $dh, $dashboards_root ) or die "Unable to read $dashboards_root: $!";
        @entries = sort grep {
               $_ ne '.'
            && $_ ne '..'
            && $_ ne 'nav'
            && -f File::Spec->catfile( $dashboards_root, $_ )
        } readdir($dh);
        closedir($dh);
    }

    my $nav_root = File::Spec->catdir( $dashboards_root, 'nav' );
    my @nav_entries;
    for my $entry ( $self->_sorted_files($nav_root) ) {
        push @nav_entries, 'nav/' . $entry;
    }
    return {
        root        => $dashboards_root,
        entries     => \@entries,
        nav_root    => $nav_root,
        nav_entries => \@nav_entries,
    };
}

# _docker_service_details($skill_path)
# Enumerates docker service folders and their files for one skill.
# Input: absolute skill root directory path.
# Output: array reference of docker service metadata hashes.
sub _docker_service_details {
    my ( $self, $skill_path ) = @_;
    my $docker_root = File::Spec->catdir( $skill_path, 'config', 'docker' );
    my @services;
    if ( -d $docker_root ) {
        opendir( my $dh, $docker_root ) or die "Unable to read $docker_root: $!";
        for my $entry (
            sort grep {
                $_ ne '.' && $_ ne '..' && -d File::Spec->catdir( $docker_root, $_ )
            } readdir($dh)
          )
        {
            my $service_root = File::Spec->catdir( $docker_root, $entry );
            my @service_files;
            for my $file ( $self->_sorted_files($service_root) ) {
                push @service_files, File::Spec->catfile( $service_root, $file );
            }
            push @services, {
                name  => $entry,
                root  => $service_root,
                files => \@service_files,
            };
        }
        closedir($dh);
    }
    return \@services;
}

# _collector_details($repo_name, $skill_path)
# Enumerates collectors declared in one skill config and derives indicator metadata.
# Input: skill repo name and absolute skill root directory path.
# Output: array reference of collector metadata hashes.
sub _collector_details {
    my ( $self, $repo_name, $skill_path ) = @_;
    my $config = $self->_read_skill_config_file($skill_path);
    my $collectors = $config->{collectors};
    return [] if ref($collectors) ne 'ARRAY';
    my @items;
    for my $job ( @{$collectors} ) {
        next if ref($job) ne 'HASH';
        next if !defined $job->{name} || $job->{name} eq '';
        my $qualified_name = $job->{name} =~ /^\Q$repo_name\E\./ ? $job->{name} : $repo_name . '.' . $job->{name};
        my $indicator = ref( $job->{indicator} ) eq 'HASH' ? $job->{indicator} : {};
        my $has_indicator = %{$indicator} ? JSON::XS::true() : JSON::XS::false();
        my %item = (
            name           => $job->{name},
            qualified_name => $qualified_name,
            command        => $job->{command},
            cwd            => $job->{cwd},
            schedule       => $job->{schedule},
            interval       => $job->{interval},
            has_indicator  => $has_indicator,
            indicator      => $indicator,
        );
        push @items, \%item;
    }
    return \@items;
}

# _read_skill_config_file($skill_path)
# Reads one skill config/config.json file directly.
# Input: absolute skill root directory path.
# Output: decoded hash reference or empty hash reference on invalid/missing JSON.
sub _read_skill_config_file {
    my ( $self, $skill_path ) = @_;
    my $config_file = File::Spec->catfile( $skill_path, 'config', 'config.json' );
    return {} if !-f $config_file;
    open my $fh, '<', $config_file or return {};
    local $/;
    my $json_text = <$fh>;
    close $fh;
    my $config = eval { decode_json($json_text) };
    return ref($config) eq 'HASH' ? $config : {};
}

# _sorted_files($root)
# Lists plain files under one directory in deterministic sorted order.
# Input: directory path string.
# Output: sorted list of child file names.
sub _sorted_files {
    my ( $self, $root ) = @_;
    return () if !$root || !-d $root;
    opendir( my $dh, $root ) or die "Unable to read $root: $!";
    my @files = sort grep {
           $_ ne '.'
        && $_ ne '..'
        && -f File::Spec->catfile( $root, $_ )
    } readdir($dh);
    closedir($dh);
    return @files;
}

# _skill_disabled($skill_path)
# Checks whether one installed skill has been disabled locally.
# Input: absolute skill root directory path.
# Output: boolean true when the disabled marker exists.
sub _skill_disabled {
    my ( $self, $skill_path ) = @_;
    return -f $self->_disabled_marker_path($skill_path) ? 1 : 0;
}

# _disabled_marker_path($skill_path)
# Returns the filesystem path of the skill-disabled marker file.
# Input: absolute skill root directory path.
# Output: marker file path string.
sub _disabled_marker_path {
    my ( $self, $skill_path ) = @_;
    return File::Spec->catfile( $skill_path, '.disabled' );
}

1;

__END__

=pod

=head1 NAME

Developer::Dashboard::SkillManager - manage installed d2 skills

=head1 SYNOPSIS

  use Developer::Dashboard::SkillManager;
  my $manager = Developer::Dashboard::SkillManager->new();

  my $result = $manager->install('git@github.com:user/skill-name.git');
  my $list = $manager->list();
  my $path = $manager->get_skill_path('skill-name');
  my $update_result = $manager->update('skill-name');
  my $uninstall_result = $manager->uninstall('skill-name');

=head1 DESCRIPTION

Manages the lifecycle of installed d2 skills:
- Install: Clone Git repositories as skills
- Uninstall: Remove skills completely
- Update: Pull latest changes from skill repositories
- List: Show all installed skills
- Resolve: Find skill paths and metadata

Skills are isolated under the active DD-OOP-LAYERS skills root such as
~/.developer-dashboard/skills/<repo-name>/ or
<project>/.developer-dashboard/skills/<repo-name>/. Explicit installs also
register their original source lines in the home root F<ddfile>, and uninstall
removes matching entries again by repo name while preserving comments and
unrelated sources.

The repository name an install source resolves to is untrusted input, whether it
arrives from an operator argument or from a F<ddfile> manifest line. Sources such
as C<owner/..> parse to a parent-directory segment, and C<File::Spec> never
collapses one, so install applies two independent guards before it touches the
filesystem: the resolved name must be exactly one ordinary relative path segment,
and the destination built from it must resolve to somewhere strictly beneath the
target skills root. Either guard failing aborts the install with an explicit
refusal instead of removing or writing outside the skills tree.

=for comment FULL-POD-DOC START

=head1 PURPOSE

This module installs, updates, removes, and lists d2 skills. It manages the on-disk skill roots under the active C<DD-OOP-LAYERS> chain, clones or updates Git-backed skill repos, prepares the expected directory layout, and helps the rest of the runtime locate the effective skill for one repo name from deepest layer back to home. Remote clones accept an optional branch; fresh installs try C<master> then C<main>, while reinstall keeps the currently checked-out named branch unless explicitly overridden.

=head1 WHY IT EXISTS

It exists because skill lifecycle management is not the same as skill execution. The dashboard needs one module that owns where skills live, how they are installed or refreshed, how layered skill roots shadow one another, and how command and bookmark dispatchers find the effective skill later.

=head1 WHEN TO USE

Use this file when changing skill install/update/uninstall behavior, the expected skill directory layout, dependency bootstrap rules for skills, or skill listing and lookup semantics.

=head1 HOW TO USE

Construct it with the active paths and, optionally, C<clone_branch =E<gt> $branch>. Call the install/update/uninstall/list methods from the C<d2 skills> helper or from tests. Leave command execution and hook handling to C<Developer::Dashboard::SkillDispatcher>.

=head1 WHAT USES IT

It is used by the C<d2 skills> command family, by the skill dispatcher, by release metadata that documents the isolated skill layout, and by skill lifecycle tests.

=head1 EXAMPLES

Example 1:

  perl -Ilib -MDeveloper::Dashboard::SkillManager -e 1

Do a direct compile-and-load check against the module from a source checkout.

Example 2:

  prove -lv t/19-skill-system.t t/20-skill-web-routes.t

Run the focused regression tests that most directly exercise this module's behavior.

Example 3:

  HARNESS_PERL_SWITCHES=-MDevel::Cover prove -lr t

Recheck the module under the repository coverage gate rather than relying on a load-only probe.

Example 4:

  prove -lr t

Put any module-level change back through the entire repository suite before release.

Example 5:

  d2 skills install --ddfile

Drive an explicit manifest install from the current directory, where F<ddfile>
targets the base home-layer F<~/.developer-dashboard/skills/> root and
F<ddfile.local> targets the current directory's nested C<skills/> tree.

Example 6:

  d2 skills install -b main git@github.com:user/example-skill.git

Install one remote skill from the named branch. Without C<-b>, a fresh
checkout tries C<master> then C<main>; reinstall preserves the installed
checkout's current branch.


=for comment FULL-POD-DOC END

=cut
