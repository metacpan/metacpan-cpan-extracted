package Developer::Dashboard::Prompt;

use strict;
use warnings;
use utf8;

our $VERSION = '6.58';

use Cwd qw(abs_path);
use File::Basename qw(basename);
use File::Spec;
use POSIX qw(strftime);

use Developer::Dashboard::PathsRegistryArg qw(require_paths_arg);
use Developer::Dashboard::PathIdentity qw(current_working_directory);

# new(%args)
# Constructs the prompt renderer.
# Input: indicators and paths objects.
# Output: Developer::Dashboard::Prompt object.
sub new {
    my ( $class, %args ) = @_;
    my $indicators = $args{indicators} || die 'Missing indicator store';
    my $paths      = require_paths_arg(%args);

    return bless {
        indicators => $indicators,
        paths      => $paths,
    }, $class;
}

# render(%args)
# Renders the shell prompt string from cached indicator and path state.
# Input: jobs count, cwd, display mode, color flag, and max-age options.
# Output: full prompt string suitable for command substitution in PS1.
sub render {
    my ( $self, %args ) = @_;

    my $jobs = defined $args{jobs} ? $args{jobs} : 0;
    my $cwd  = $args{cwd} ? $args{cwd} : current_working_directory();
    my $mode = $args{mode} || 'compact';
    my $color = exists $args{color} ? $args{color} : 0;
    my $max_age = defined $args{max_age} ? $args{max_age} : 300;
    my $no_indicators = $args{no_indicators} ? 1 : 0;
    $no_indicators = 1 if !$no_indicators && $self->_tmux_status_active;
    my $project = $self->{paths}->project_root_for($cwd);
    my $home = $self->{paths}->home;
    my $cwd_for_home = $cwd // '';
    my $home_for_match = $home // '';
    # Home and cwd can arrive spelled with different separators on Windows:
    # abs_path spells with forward slashes while catdir spells with
    # backslashes, so a literal prefix match never shortens the home
    # directory there. Normalise both to forward slashes first; the
    # captured suffix is then already in the ~/... form the prompt shows.
    $cwd_for_home =~ s{\\}{/}g;
    $home_for_match =~ s{\\}{/}g;
    $cwd_for_home =~ s{\A/private(?=/var/folders/)}{};
    $home_for_match =~ s{\A/private(?=/var/folders/)}{};
    if ( defined $home_for_match && $home_for_match ne ''
        && $cwd_for_home =~ /^\Q$home_for_match\E(.*)\z/ )
    {
        my $suffix = $1;
        $cwd = length $suffix ? "~$suffix" : "Home: $home";
    }

    my @indicator_parts = $no_indicators
      ? ()
      : $self->_indicator_parts(
          color    => $color,
          max_age  => $max_age,
          mode     => $mode,
          platform => $args{platform},
      );

    my $ticket = defined $ENV{WORKSPACE_REF} && $ENV{WORKSPACE_REF} ne ''
      ? $ENV{WORKSPACE_REF}
      : ( defined $ENV{TICKET_REF} ? $ENV{TICKET_REF} : '' );
    my @info_parts = @indicator_parts;
    push @info_parts, "🎫:$ticket" if $ticket ne '';
    my $info = @info_parts ? join( ' ', @info_parts ) : '';
    my $branch = $self->_git_branch($project);
    my $jobs_suffix = $jobs ? " ($jobs jobs)" : '';
    my $branch_suffix = $branch ? " 🌿$branch" : '';

    return sprintf "(%s)%s [%s]%s%s\n> ",
      $self->_timestamp,
      ( $info ne '' ? " $info" : '' ),
      $cwd,
      $jobs_suffix,
      $branch_suffix;
}

# render_tmux_status(%args)
# Renders the tmux status-line indicator fragment without prompt-only details.
# Input: optional color flag, max-age threshold, requested line, and width.
# Output: one or two indicator-status lines joined by newlines when no explicit line is requested.
sub render_tmux_status {
    my ( $self, %args ) = @_;
    my $line = $args{line} || '';
    my ( $top, $bottom ) = $self->_tmux_status_lines(%args);
    return $top    if $line eq 'top';
    return $bottom if $line eq 'bottom';
    return join "\n", grep { $_ ne q{} } ( $top, $bottom );
}

# _timestamp()
# Renders the prompt timestamp in the older shell-helper format.
# Input: none.
# Output: local timestamp string as YYYY-MM-DD HH:MM:SS.
sub _timestamp {
    return strftime( '%Y-%m-%d %H:%M:%S', localtime );
}

# _collector_store()
# The collector status store over this prompt's own paths, built on
# first use. The prompt's lifecycle feed: stop state lives on the
# collector records, not the indicator records it otherwise reads.
# Input: none.
# Output: a Developer::Dashboard::Collector instance.
sub _collector_store {
    my ($self) = @_;
    return $self->{_collector_store} ||= do {
        require Developer::Dashboard::Collector;
        Developer::Dashboard::Collector->new( paths => $self->{paths} );
    };
}

# _indicator_is_stopped($indicator)
# Reports whether an indicator's collector stands user-stopped: its
# status record's stopped_at - written by exactly one writer, the
# stop path, and never cleared - stands under the settled tie rule
# (issue 294, one rule on every surface): a stop stands unless a
# start or completion is stamped strictly later than it, and a stop
# stamped in the same second as the last completion stands, because
# the stop is the later write. An unreadable or absent record is not
# a stop, and a prompt render never dies on the check.
# Input: indicator record hash reference.
# Output: 1 when the collector stands stopped, otherwise 0.
sub _indicator_is_stopped {
    my ( $self, $indicator ) = @_;
    my $name = $indicator->{name};
    return 0 if !defined $name || $name eq '';
    my $record = eval { $self->_collector_store->read_status($name) };
    return 0 if ref($record) ne 'HASH';
    my $stopped = $record->{stopped_at};
    return 0 if !defined $stopped || ref($stopped) || $stopped eq '';
    for my $field (qw(last_started_at last_completed_at)) {
        my $later = $record->{$field};
        return 0 if defined $later && !ref($later) && $later gt $stopped;
    }
    return 1;
}

# _indicator_parts(%args)
# Builds formatted indicator fragments for prompt and page-header rendering.
# Input: display mode, color flag, and max-age threshold.
# Output: list of formatted indicator strings.
sub _indicator_parts {
    my ( $self, %args ) = @_;
    my $mode = $args{mode} || 'compact';
    my $color = exists $args{color} ? $args{color} : 0;
    my $max_age = defined $args{max_age} ? $args{max_age} : 300;
    my $platform = $args{platform};

    my @indicator_parts;
    for my $indicator ( $self->{indicators}->list_indicators ) {
        next if exists $indicator->{prompt_visible} && !$indicator->{prompt_visible};
        # Michael's lifecycle control on ps1: a user-stopped collector
        # leaves the prompt line on every platform, as it leaves the
        # menu. The stop lives on the collector's own status record,
        # not the indicator record, so the comparison reads that
        # record as the second feed.
        next if $self->_indicator_is_stopped($indicator);
        # Item 90 amendment: on macOS a macmenu-true collector is moved
        # to the menu bar and leaves the prompt line, saving terminal
        # space. Only a caller that names the macOS platform takes the
        # move; every other platform, and every caller that names none,
        # renders the collector as today. The record's own macmenu key
        # is read tolerantly - a prompt render never dies on it.
        next
          if defined $platform && $platform eq 'macos'
          && defined $indicator->{macmenu} && $indicator->{macmenu};
        my $status_icon = $self->{indicators}->prompt_status_icon($indicator);
        my $icon = defined $indicator->{icon} ? $indicator->{icon} : '';
        # Item 99: the collector name is an identity key, never display
        # text - there is no fallback to the name, and a label equal to
        # the name counts as no label.
        my $label = defined $indicator->{label} ? $indicator->{label} : '';
        $label = '' if $label ne '' && defined $indicator->{name} && $label eq $indicator->{name};
        my $stale = $self->{indicators}->is_stale( $indicator, max_age => $max_age ) ? 1 : 0;
        my $part = $mode eq 'extended'
          ? join( '', grep { defined && $_ ne '' } $status_icon, $icon, $label )
          : join( '', grep { $_ ne '' } $status_icon, ( $icon || substr( $label, 0, 1 ) ) );
        if ($color) {
            my $status = $indicator->{status} || '';
            my $ansi = $stale ? "\e[33m" : $status =~ /^(ok|clean)$/ ? "\e[32m" : $status =~ /^(missing|error|dirty|down)$/ ? "\e[31m" : "\e[36m";
            $part = $ansi . $part . "\e[0m";
        }
        push @indicator_parts, $part;
    }

    return @indicator_parts;
}

# _tmux_status_active()
# Determines whether the current shell should suppress inline prompt indicators
# because a dashboard-managed tmux ticket session owns the status area.
# Input: none.
# Output: boolean true when tmux status owns the indicator strip.
sub _tmux_status_active {
    return 0 if !defined $ENV{TMUX} || $ENV{TMUX} eq '';
    return 1
      if defined $ENV{DEVELOPER_DASHBOARD_TMUX_STATUS}
      && $ENV{DEVELOPER_DASHBOARD_TMUX_STATUS} ne ''
      && $ENV{DEVELOPER_DASHBOARD_TMUX_STATUS} ne '0';
    return 1 if defined $ENV{WORKSPACE_REF} && $ENV{WORKSPACE_REF} ne '';
    return 1 if defined $ENV{TICKET_REF} && $ENV{TICKET_REF} ne '';
    return 0;
}

# _tmux_status_lines(%args)
# Splits the tmux indicator strip into one or two lines based on the available
# tmux width so ticket sessions can keep the normal tmux session/window line
# below the dashboard-owned indicator area.
# Input: optional color flag, max-age threshold, and width in terminal cells.
# Output: two-element list containing the primary indicator line and optional
# overflow line.
sub _tmux_status_lines {
    my ( $self, %args ) = @_;
    my $color = exists $args{color} ? $args{color} : 0;
    my $max_age = defined $args{max_age} ? $args{max_age} : 300;
    my $width = defined $args{width} && $args{width} =~ /\A\d+\z/ ? $args{width} + 0 : 0;
    my @parts = $self->_indicator_parts(
        color    => $color,
        max_age  => $max_age,
        mode     => 'compact',
        platform => $args{platform},
    );
    my $timestamp = "🕒" . $self->_timestamp;
    @parts = ( @parts, $timestamp );
    return ( $timestamp, q{} ) if @parts == 1;

    my $top = q{};
    my @bottom_parts;
    for my $part (@parts) {
        my $candidate = $top eq q{} ? $part : "$top $part";
        if ( $width > 0 && $top ne q{} && length( _strip_ansi($candidate) ) > $width ) {
            push @bottom_parts, $part;
            next;
        }
        $top = $candidate;
    }

    my $bottom = join ' ', @bottom_parts;
    return ( $top, $bottom );
}

# _strip_ansi($text)
# Removes ANSI colour escapes before width calculations.
# Input: text string that may contain ANSI SGR codes.
# Output: plain text string with ANSI SGR sequences removed.
sub _strip_ansi {
    my ($text) = @_;
    $text = '' if !defined $text;
    $text =~ s/\e\[[0-9;]*m//g;
    return $text;
}

# _git_branch($project_root)
# Reads the current git branch for a project root directly from git metadata
# without shelling out, so prompt rendering stays cheap on slower systems.
# Input: project root directory path.
# Output: branch name string, detached HEAD short SHA, or undef when unavailable.
sub _git_branch {
    my ( $self, $project_root ) = @_;
    return if !$project_root || !-d $project_root;

    my $git_dir = $self->_git_metadata_dir($project_root) || return;
    my $head_file = File::Spec->catfile( $git_dir, 'HEAD' );
    return if !-f $head_file;

    open my $head_fh, '<', $head_file or return;
    my $head = <$head_fh>;
    close $head_fh;
    return if !defined $head;
    $head =~ s/\s+\z//;

    if ( $head =~ /^ref:\s+(.+)$/ ) {
        my $reference = $1;
        return $1 if $reference =~ m{\Arefs/heads/(.+)\z};
        if ( $reference =~ m{\Arefs/remotes/([^/]+)/(.+)\z} ) {
            my ( $remote, $branch ) = ( $1, $2 );
            return "$remote/$branch" if $remote ne 'origin';

            my $remote_commit = $self->_git_ref_commit( $git_dir, $reference );
            my $local_commit = $self->_git_ref_commit( $git_dir, "refs/heads/$branch" );
            return $branch
              if defined $remote_commit
              && defined $local_commit
              && lc($remote_commit) eq lc($local_commit);

            return "origin/$branch";
        }
        return basename($reference);
    }

    my $origin_branch = $head =~ /\A[0-9a-f]{40,64}\z/i
      ? $self->_origin_branch_for_commit( $git_dir, $head )
      : undef;
    return $origin_branch if defined $origin_branch;

    return substr( $head, 0, 7 ) if $head =~ /\A[0-9a-f]{7,40}\z/i;
    return;
}

# _origin_branch_for_commit($git_dir, $commit)
# Finds an origin remote-tracking branch whose loose or packed ref points to a
# detached HEAD commit, allowing the prompt to show a useful branch label
# instead of a short object id after `git checkout origin/<branch>`.
# Input: git metadata directory path and full hexadecimal commit id.
# Output: matching local branch name when it points to this commit, otherwise
# the complete origin/<branch> name, or undef.
sub _origin_branch_for_commit {
    my ( $self, $git_dir, $commit ) = @_;
    return if !defined $git_dir || $git_dir eq '';
    return if !defined $commit || $commit !~ /\A[0-9a-f]{40,64}\z/i;

    my %matches;
    my $origin_root = File::Spec->catdir( $git_dir, 'refs', 'remotes', 'origin' );
    if ( -d $origin_root && !-l $origin_root ) {
        my @directories = ($origin_root);
        while (@directories) {
            my $directory = shift @directories;
            opendir my $dh, $directory or die "Unable to open $directory: $!";
            my @entries = sort grep { $_ ne '.' && $_ ne '..' } readdir $dh;
            closedir $dh or die "Unable to close $directory: $!";

            for my $entry (@entries) {
                my $path = File::Spec->catfile( $directory, $entry );
                next if -l $path;
                if ( -d $path ) {
                    push @directories, $path;
                    next;
                }
                next if !-f $path;

                my $branch = File::Spec->abs2rel( $path, $origin_root );
                $branch =~ s{\\}{/}g;
                next if $branch eq 'HEAD';
                open my $ref_fh, '<', $path or die "Unable to open $path: $!";
                my $ref = <$ref_fh>;
                close $ref_fh or die "Unable to close $path: $!";
                next if !defined $ref || $ref !~ /\A([0-9a-f]{40,64})\s*\z/i;
                $matches{$branch} = 1 if lc($1) eq lc($commit);
            }
        }
    }

    my $packed_refs = File::Spec->catfile( $git_dir, 'packed-refs' );
    if ( -f $packed_refs && !-l $packed_refs ) {
        open my $packed_fh, '<', $packed_refs or die "Unable to open $packed_refs: $!";
        while ( my $line = <$packed_fh> ) {
            next if $line =~ /\A\^/;
            next if $line !~ /\A([0-9a-f]{40,64})\s+refs\/remotes\/origin\/(.+?)\s*\z/i;
            my ( $ref_commit, $branch ) = ( $1, $2 );
            $matches{$branch} = 1 if $branch ne 'HEAD' && lc($ref_commit) eq lc($commit);
        }
        close $packed_fh or die "Unable to close $packed_refs: $!";
    }

    for my $branch ( sort keys %matches ) {
        my $local_commit = $self->_git_ref_commit( $git_dir, "refs/heads/$branch" );
        return $branch
          if defined $local_commit
          && lc($local_commit) eq lc($commit);
    }

    my ($branch) = sort keys %matches;
    return defined $branch ? "origin/$branch" : undef;
}

# _git_ref_commit($git_dir, $reference)
# Reads an exact loose or packed branch ref while refusing symlinked metadata.
# Input: Git metadata directory and a refs/heads or refs/remotes ref name.
# Output: full hexadecimal object id, or undef when the ref is unavailable.
sub _git_ref_commit {
    my ( $self, $git_dir, $reference ) = @_;
    return if !defined $git_dir || !defined $reference;
    return if $reference !~ m{\Arefs/(?:heads|remotes)/([A-Za-z0-9._/-]+)\z};
    my @parts = split m{/}, $1;
    return if grep { $_ eq '' || $_ eq '.' || $_ eq '..' || /\.lock\z/ } @parts;

    my $path = File::Spec->catfile( $git_dir, split m{/}, $reference );
    my $parent = $git_dir;
    for my $part ( split m{/}, $reference ) {
        $parent = File::Spec->catfile( $parent, $part );
        return if -l $parent;
    }
    if ( -f $path ) {
        open my $ref_fh, '<', $path or die "Unable to open $path: $!";
        my $line = <$ref_fh>;
        close $ref_fh or die "Unable to close $path: $!";
        return $1 if defined $line && $line =~ /\A([0-9a-f]{40,64})\s*\z/i;
    }

    my $packed_refs = File::Spec->catfile( $git_dir, 'packed-refs' );
    return if !-f $packed_refs || -l $packed_refs;
    open my $packed_fh, '<', $packed_refs or die "Unable to open $packed_refs: $!";
    while ( my $line = <$packed_fh> ) {
        next if $line =~ /\A\^/;
        if ( $line =~ /\A([0-9a-f]{40,64})\s+\Q$reference\E\s*\z/i ) {
            my $commit = $1;
            close $packed_fh or die "Unable to close $packed_refs: $!";
            return $commit;
        }
    }
    close $packed_fh or die "Unable to close $packed_refs: $!";
    return;
}

# _git_metadata_dir($project_root)
# Resolves the concrete git metadata directory for normal repos and worktrees.
# Input: project root directory path.
# Output: absolute git metadata directory path or undef when unavailable.
sub _git_metadata_dir {
    my ( $self, $project_root ) = @_;
    return if !defined $project_root || $project_root eq '';

    my $git_path = File::Spec->catfile( $project_root, '.git' );
    return $git_path if -d $git_path;
    return if !-f $git_path;

    open my $git_fh, '<', $git_path or return;
    my $line = <$git_fh>;
    close $git_fh;
    return if !defined $line;
    $line =~ s/\s+\z//;
    return if $line !~ /^gitdir:\s*(.+)$/;

    my $git_dir = $1;
    $git_dir = File::Spec->catdir( $project_root, $git_dir )
      if !File::Spec->file_name_is_absolute($git_dir);
    my $resolved = abs_path($git_dir);
    # abs_path spells with forward slashes on Windows; canonicalise so the
    # returned metadata directory spells like every other registry path.
    return File::Spec->canonpath($resolved) if defined $resolved && -d $resolved;
    return if !-d $git_dir;
    return File::Spec->canonpath($git_dir);
}

1;

__END__

=head1 NAME

Developer::Dashboard::Prompt - prompt rendering for Developer Dashboard

=head1 SYNOPSIS

  my $prompt = Developer::Dashboard::Prompt->new(
      paths      => $paths,
      indicators => $indicators,
  );
  print $prompt->render(jobs => 1);

=head1 DESCRIPTION

This module renders the shell prompt from cached indicator state, current
directory context, and git metadata. It is designed to stay fast enough for
per-prompt execution. The prompt renderer is shared by every generated shell
adapter, so branch labels are not shell-specific. The C<d2 ps1> command
itself does not render through this module: it runs the native prompt
engine in C<Developer::Dashboard::Ps1>, which renders this same prompt
format byte for byte. This module remains the renderer for the prompt's
other consumers, and the format it produces is the format the engine
produces. Local branch names retain
their complete slash-delimited names. A detached HEAD that matches an
C<origin> remote-tracking ref displays C<origin/branch> unless the same-named
local branch points to the same commit, in which case the redundant prefix is
omitted. Other remote names are retained. Loose and packed refs are supported,
but symlinked ref paths and packed-ref files are not followed. An unmatched
detached HEAD keeps its short commit id.

=head1 METHODS

=head2 new

Construct a prompt renderer.

=head2 render

Return the full prompt string.

=for comment FULL-POD-DOC START

=head1 PURPOSE

This module renders the dashboard prompt fragment. It reads indicators, collector status, current cwd, job counts, and ticket context, then turns that state into the compact or extended prompt text used by shell bootstraps and prompt refresh commands.

=head1 WHY IT EXISTS

It exists because prompt rendering is a product feature with its own ordering and icon rules. Putting that logic in one module keeps bash, zsh, POSIX sh, and PowerShell prompt behavior aligned.

=head1 WHEN TO USE

Use this file when changing prompt shape, indicator ordering, icon/status rendering, compact versus extended prompt output, or the prompt command arguments exposed through C<d2 ps1>.

=head1 HOW TO USE

Construct it with the active paths and state stores, then call the prompt-rendering method that matches the requested mode. Shell helper scripts should consume the rendered string rather than rebuilding prompt logic in shell code.

=head1 WHAT USES IT

It is used by the dashboard core helper and by the WebSocket server's
prompt rendering, by integration smoke runs that verify prompt text, and
by prompt-focused regression tests. The C<d2 ps1> command renders through
the native prompt engine in C<Developer::Dashboard::Ps1> instead.

=head1 EXAMPLES

Example 1:

  perl -Ilib -MDeveloper::Dashboard::Prompt -e 1

Do a direct compile-and-load check against the module from a source checkout.

Example 2:

  prove -lv t/02-indicator-collector.t

Run the focused regression tests that most directly exercise this module's behavior.

Example 3:

  HARNESS_PERL_SWITCHES=-MDevel::Cover prove -lr t

Recheck the module under the repository coverage gate rather than relying on a load-only probe.

Example 4:

  prove -lr t

Put any module-level change back through the entire repository suite before release.


=for comment FULL-POD-DOC END

=cut
