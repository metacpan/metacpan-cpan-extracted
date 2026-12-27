use v5.40;
use experimental qw[class builtin];
#
class Xeno::Repo v0.0.3 {
    use File::Basename qw[basename];
    use File::Path qw[make_path remove_tree];
    use File::Spec;
    use Xeno::Fetch;
    use Xeno::Recipe;
    use Xeno::Util;
    use Xeno::Version;
    #
    my $DEFAULT_REPO_URL = 'https://github.com/xenofiles/packages.git';
    my $DEFAULT_RAW_URL  = 'https://raw.githubusercontent.com/xenofiles/packages/refs/heads/main';
    #
    field $cache_dir          : param : reader = undef;
    field $local_dirs         : param = undef;
    field $repos              : param = undef;
    field $use_default_paths  : param = true;
    field $auto_sync          : param = false;
    field $offline            : param : reader = undef;
    field $fetcher            : param : reader = undef;
    field $http_client        : param = undef;
    field $git_bin            : param = undef;
    field $allow_raw_fallback : param = false;
    field $_git_is_win_on_cygwin = false;
    #
    my sub safe_repo_name ($name) {
        die "Repository name must be non-empty\n" unless defined $name && $name =~ /\S/;
        my $clean = trim($name);
        die "Invalid repository name '$name'\n" unless $clean =~ /\A[A-Za-z0-9._-]+\z/;
        return $clean;
    }
    my sub validate_pkg_name ($pkg) {
        return false unless defined $pkg && $pkg =~ /\S/;
        return false if $pkg eq '.' || $pkg eq '..' || $pkg =~ m{[/\\]|\.\.};
        return true;
    }
    my $TMP_SEQ = 0;
    my sub _run_git_checked ( $err_label, @cmd ) {
        my $tmp_log = File::Spec->catfile( File::Spec->tmpdir, "xeno_git_$$.tmp." . ( ++$TMP_SEQ ) . ".log" );
        open my $old_out, '>&', \*STDOUT;
        open my $old_err, '>&', \*STDERR;
        open STDOUT,      '>',  File::Spec->devnull;
        open STDERR,      '>',  $tmp_log;
        my $rc = system(@cmd);
        open STDOUT, '>&', $old_out if $old_out;
        open STDERR, '>&', $old_err if $old_err;
        close $old_out if $old_out;
        close $old_err if $old_err;
        my $err_txt = -f $tmp_log ? eval { Xeno::Util::read_text($tmp_log) } // '' : '';
        unlink $tmp_log if -f $tmp_log;
        return true     if $rc == 0;
        chomp $err_txt;
        die "$err_label" . ( $err_txt ne '' ? ": $err_txt" : '' ) . "\n";
    }
    ADJUST {
        $cache_dir = File::Spec->canonpath( $cache_dir // Xeno::Util::default_cache_dir() );
        $offline //= ( $ENV{XENO_OFFLINE} ? true : false );
        $fetcher //= Xeno::Fetch->new( offline => $offline, ( defined($http_client) ? ( http_client => $http_client ) : () ) );
        $git_bin = Xeno::Util::find_bin( 'git', $^O ) unless defined $git_bin;
        $git_bin = undef if defined($git_bin) && $git_bin eq '';
        if ( $^O eq 'cygwin' && defined $git_bin ) {
            my ( $ep, $rc ) = Xeno::Util::capture_cmd( $git_bin, '--exec-path' );
            my $win = ( $rc == 0 && $ep =~ /\A[A-Za-z]:/ );
            if ( !$win ) {

                # Some Windows Git builds report a non-drive exec-path but still
                # require Windows-native paths (not Cygwin /tmp/...) for -C/URLs.
                my ( $ver, $vrc ) = Xeno::Util::capture_cmd( $git_bin, '--version' );
                $win = ( $vrc == 0 && $ver =~ /\bwindows\b/i );
            }
            $_git_is_win_on_cygwin = $win;
        }
        #
        if ( !defined $local_dirs ) {
            my @dirs;
            if ($use_default_paths) {
                my $sep = Xeno::Util::is_windows_os($^O) ? ';' : ':';
                push @dirs, grep { $_ ne '' } split( /\Q$sep\E/, $ENV{XENO_RECIPES} // '' );
                push @dirs, './xenofiles';
            }
            $local_dirs = \@dirs;
        }
        else {
            $local_dirs = [ $local_dirs->@* ];
        }
        #
        if ( defined $repos ) {
            $repos = [ map { +{ $_->%* } } $repos->@* ];
        }
        elsif ( -f $self->repos_config_path ) {
            $repos = [];
            $self->load_repos;
        }
        elsif ($use_default_paths) {
            $repos = [
                {   name    => 'default',
                    url     => $ENV{XENO_REPO_URL}    // $DEFAULT_REPO_URL,
                    branch  => $ENV{XENO_REPO_BRANCH} // 'main',
                    rev     => $ENV{XENO_REPO_REV},
                    raw_url => $ENV{XENO_RAW_URL} // $DEFAULT_RAW_URL
                }
            ];
        }
        else {
            $repos = [];
        }
    }
    #
    method repos_config_path () { File::Spec->catfile( $cache_dir, 'repos.json' ) }
    method repo_dir      ($name) { File::Spec->catdir( $cache_dir, 'repos', safe_repo_name($name) ) }
    method raw_cache_dir ($name) { File::Spec->catdir( $cache_dir, 'raw',   safe_repo_name($name) ) }

    method shard_for ($pkg) {
        die "Invalid package name for xenofile lookup: '" . ( $pkg // '' ) . "'\n" unless validate_pkg_name($pkg);
        my $lower = lc($pkg);
        return $1 if $lower =~ /\A([a-z0-9])/;
        return '_';
    }

    method local_dirs () {
        grep { defined($_) && $_ ne '' && -d $_ } $local_dirs->@*;
    }

    method list_repos () {
        map { +{ $_->%* } } $repos->@*;
    }

    method add_repo (%spec) {
        my $name = safe_repo_name( $spec{name} );
        die "Repository '$name' requires 'url' or 'raw_url'\n" unless defined( $spec{url} ) || defined( $spec{raw_url} );
        my $entry = { name => $name, url => $spec{url}, branch => $spec{branch} // 'main', rev => $spec{rev}, raw_url => $spec{raw_url} };
        $repos = [ grep { $_->{name} ne $name } $repos->@* ];
        if ( $spec{prepend} ) {
            unshift $repos->@*, $entry;
        }
        else {
            push $repos->@*, $entry;
        }
        return $entry;
    }

    method remove_repo ($name) {
        my $clean  = safe_repo_name($name);
        my $before = scalar( $repos->@* );
        $repos = [ grep { $_->{name} ne $clean } $repos->@* ];
        my $dir = $self->repo_dir($clean);
        remove_tree($dir) if -d $dir;
        return scalar( $repos->@* ) < $before;
    }

    method save_repos () {
        my $cfg = $self->repos_config_path;
        Xeno::Util::ensure_dir($cache_dir);
        Xeno::Util::write_json( $cfg, { repos => $repos }, pretty => true );
        return $cfg;
    }

    method load_repos () {
        my $cfg = $self->repos_config_path;
        return () unless -f $cfg;
        my $data = Xeno::Util::read_json($cfg);
        $repos = [ map { +{ $_->%* } } ( $data->{repos} // [] )->@* ];
        return $self->list_repos;
    }

    method sync_repo ( $repo, %opts ) {
        my $entry = ref($repo) eq 'HASH' ? $repo : ( grep { $_->{name} eq $repo } $repos->@* )[0] // die "Unknown repository '$repo'\n";
        return undef                                                            unless defined $entry->{url};
        die "Cannot sync repository '$entry->{name}': 'git' is not available\n" unless defined $git_bin && $git_bin ne '';
        my $dir     = $self->repo_dir( $entry->{name} );
        my $git_dir = $self->_git_path($dir);
        my $git_url = $self->_git_url_for_cmd( $entry->{url} );
        if ( !-d File::Spec->catdir( $dir, '.git' ) ) {
            return undef if $offline || $opts{offline};
            make_path( File::Spec->catdir( $cache_dir, 'repos' ) );
            my @clone = ( $git_bin, 'clone', '--quiet', '--depth=1' );
            push @clone, '--branch', $entry->{branch} if defined $entry->{branch} && !defined $entry->{rev};
            push @clone, $git_url,   $git_dir;
            _run_git_checked( "git clone failed for repository '$entry->{name}' ($entry->{url})", @clone );
        }
        elsif ( $opts{update} && !$offline && !$opts{offline} ) {
            _run_git_checked( "git pull failed for repository '$entry->{name}'", $git_bin, '-C', $git_dir, 'pull', '--quiet', '--ff-only' );
        }
        if ( defined $entry->{rev} && !$offline && !$opts{offline} ) {
            eval { _run_git_checked( '', $git_bin, '-C', $git_dir, 'fetch', '--quiet', '--depth=1', 'origin', $entry->{rev} ) };
            _run_git_checked( "git checkout failed for rev '$entry->{rev}' in '$entry->{name}'",
                $git_bin, '-C', $git_dir, 'checkout', '--quiet', $entry->{rev} );
        }
        return $dir;
    }

    method update (%opts) {
        die "Cannot update repositories in offline mode\n" if $offline;
        my @synced;
        for my $entry ( $repos->@* ) {
            next unless defined $entry->{url};
            push @synced, $self->sync_repo( $entry, %opts, update => true );
        }
        return @synced;
    }

    method _repo_xenofile_roots (%opts) {
        my @roots;
        for my $entry ( $repos->@* ) {
            my $dir = $self->repo_dir( $entry->{name} );
            if ( !-d File::Spec->catdir( $dir, '.git' ) ) {
                if ( ( $opts{auto_sync} // $auto_sync ) && !$offline && defined($git_bin) && defined( $entry->{url} ) ) {
                    try { $self->sync_repo($entry) } catch ($e) {
                        warn $e
                    }
                }
            }
            next unless -d $dir;
            my $sub_xenofiles = File::Spec->catdir( $dir, 'xenofiles' );
            push @roots, ( -d $sub_xenofiles ? $sub_xenofiles : $dir );
        }
        return @roots;
    }

    method _fetch_raw_xenofile ( $pkg, $shard ) {
        return undef if $offline && !defined($http_client);
        for my $entry ( $repos->@* ) {
            next unless defined $entry->{raw_url} && $entry->{raw_url} ne '';
            ( my $base = $entry->{raw_url} ) =~ s{/+\z}{};
            my $raw_shard_dir = File::Spec->catdir( $self->raw_cache_dir( $entry->{name} ), $shard );
            my @candidates    = (
                [ "$base/$shard/$pkg/xenofile.pl", File::Spec->catfile( $raw_shard_dir, $pkg, 'xenofile.pl' ) ],
                [ "$base/$shard/$pkg/$pkg.pl",     File::Spec->catfile( $raw_shard_dir, $pkg, "$pkg.pl" ) ],
                [ "$base/$shard/$pkg.pl", File::Spec->catfile( $raw_shard_dir, "$pkg.pl" ) ],
                [ "$base/$shard/$pkg.pm", File::Spec->catfile( $raw_shard_dir, "$pkg.pm" ) ],
                [ "$base/$pkg.pl",        File::Spec->catfile( $raw_shard_dir, "$pkg.pl" ) ],
                [ "$base/$pkg.pm",        File::Spec->catfile( $raw_shard_dir, "$pkg.pm" ) ]
            );
            for my $pair (@candidates) {
                my ( $url, $dest ) = @$pair;
                my $res = $fetcher->get( $url, soft_offline => true );
                next unless $res->{success} && defined $res->{content};
                Xeno::Util::ensure_parent_dir($dest);
                Xeno::Util::write_bytes( $dest, $res->{content} );
                return $dest;
            }
        }
        return undef;
    }

    method _find_cached_raw_xenofile ( $pkg, $shard ) {
        for my $entry ( $repos->@* ) {
            my $dir = File::Spec->catdir( $self->raw_cache_dir( $entry->{name} ), $shard );
            for my $p (
                File::Spec->catfile( $dir, $pkg, 'xenofile.pl' ),
                File::Spec->catfile( $dir, $pkg, "$pkg.pl" ),
                File::Spec->catfile( $dir, "$pkg.pl" ),
                File::Spec->catfile( $dir, "$pkg.pm" )
            ) {
                return $p if -f $p;
            }
        }
        return undef;
    }

    method _git_path ($p) {
        return Xeno::Util::git_path_for_cmd( $p, $_git_is_win_on_cygwin );
    }

    method _git_url_for_cmd ($url) {
        return Xeno::Util::git_url_for_cmd( $url, $_git_is_win_on_cygwin );
    }

    method find_xenofile ( $pkg, %opts ) {
        return undef unless validate_pkg_name($pkg);
        my $shard = $self->shard_for($pkg);

        # Local override directories (package-dir first, then sharded flat, then flat)
        for my $dir ( $self->local_dirs ) {
            for my $path (
                File::Spec->catfile( $dir, $shard, $pkg, 'xenofile.pl' ),
                File::Spec->catfile( $dir, $shard, $pkg, "$pkg.pl" ),
                File::Spec->catfile( $dir, $shard, "$pkg.pl" ),
                File::Spec->catfile( $dir, $shard, "$pkg.pm" ),
                File::Spec->catfile( $dir, "$pkg.pl" ),
                File::Spec->catfile( $dir, "$pkg.pm" )
            ) {
                return $path if -f $path;
            }
        }

        # Check local raw cache first (already downloaded individual xenofiles)
        if ( my $cached = $self->_find_cached_raw_xenofile( $pkg, $shard ) ) {
            return $cached;
        }

        # Check already-synced Git repositories (local or remote)
        for my $root ( $self->_repo_xenofile_roots( %opts, auto_sync => false ) ) {
            for my $path (
                File::Spec->catfile( $root, $shard, $pkg, 'xenofile.pl' ),
                File::Spec->catfile( $root, $shard, $pkg, "$pkg.pl" ),
                File::Spec->catfile( $root, $shard, "$pkg.pl" ),
                File::Spec->catfile( $root, $shard, "$pkg.pm" ),
                File::Spec->catfile( $root, "$pkg.pl" ),
                File::Spec->catfile( $root, "$pkg.pm" )
            ) {
                return $path if -f $path;
            }
        }

        # If a repo has a Git URL but hasn't been cloned yet, try auto-syncing it shallowly on-demand
        if ( !$offline && !$opts{offline} && defined($git_bin) ) {
            for my $entry ( $repos->@* ) {
                next unless defined $entry->{url} && $entry->{url} ne '';
                my $dir = $self->repo_dir( $entry->{name} );
                if ( !-d File::Spec->catdir( $dir, '.git' ) ) {
                    eval { $self->sync_repo( $entry, offline => false ) };
                }
                if ( -d $dir ) {
                    my $sub_xenofiles = File::Spec->catdir( $dir, 'xenofiles' );
                    my $root          = -d $sub_xenofiles ? $sub_xenofiles : $dir;
                    for my $path (
                        File::Spec->catfile( $root, $shard, $pkg, 'xenofile.pl' ),
                        File::Spec->catfile( $root, $shard, $pkg, "$pkg.pl" ),
                        File::Spec->catfile( $root, $shard, "$pkg.pl" ),
                        File::Spec->catfile( $root, $shard, "$pkg.pm" ),
                        File::Spec->catfile( $root, "$pkg.pl" ),
                        File::Spec->catfile( $root, "$pkg.pm" )
                    ) {
                        return $path if -f $path;
                    }
                }
            }
        }

        # Raw HTTP/HTTPS fallback across all configured raw_url endpoints
        if ( $opts{fetch_raw} // ( !defined($git_bin) || $allow_raw_fallback || $opts{allow_raw_fallback} ) ) {
            my $raw = $self->_fetch_raw_xenofile( $pkg, $shard ) // $self->_find_cached_raw_xenofile( $pkg, $shard );
            return $raw if defined $raw;
        }
        return $self->_find_cached_raw_xenofile( $pkg, $shard ) if $offline;
        return undef;
    }

    method load ( $pkg, %opts ) {
        my $file = $self->find_xenofile( $pkg, %opts ) // return undef;
        return Xeno::Recipe->load_file($file);
    }

    method load_from_dirs ( $pkg, @dirs ) {
        return undef unless validate_pkg_name($pkg);
        my $shard = $self->shard_for($pkg);
        for my $dir (@dirs) {
            next unless defined $dir && $dir ne '' && -d $dir;
            for my $path (
                File::Spec->catfile( $dir, $shard, $pkg, 'xenofile.pl' ),
                File::Spec->catfile( $dir, $shard, $pkg, "$pkg.pl" ),
                File::Spec->catfile( $dir, $shard, "$pkg.pl" ),
                File::Spec->catfile( $dir, $shard, "$pkg.pm" ),
                File::Spec->catfile( $dir, "$pkg.pl" ),
                File::Spec->catfile( $dir, "$pkg.pm" )
            ) {
                return Xeno::Recipe->load_file($path) if -f $path;
            }
        }
        return undef;
    }

    method list_names (%opts) {
        my %seen;
        my $scan_dir = sub ($base) {
            return unless defined $base && -d $base;
            opendir my $dh, $base or return;
            my @entries = grep { $_ ne '.' && $_ ne '..' && $_ ne '.git' } readdir $dh;
            closedir $dh;
            for my $e (@entries) {
                my $full = File::Spec->catdir( $base, $e );
                if ( -f $full && $e =~ /\A(.+)\.(?:pl|pm)\z/ ) {
                    $seen{$1} = true;
                }
                elsif ( -d $full ) {
                    opendir my $sdh, $full or next;
                    for my $sub ( grep { $_ ne '.' && $_ ne '..' } readdir $sdh ) {
                        my $sub_path = File::Spec->catdir( $full, $sub );
                        if ( -f $sub_path && $sub eq 'xenofile.pl' ) {
                            $seen{$e} = true;
                        }
                        elsif ( -f $sub_path && $sub =~ /\A(.+)\.(?:pl|pm)\z/ ) {
                            $seen{$1} = true;
                        }
                        elsif ( -d $sub_path ) {
                            if ( -f File::Spec->catfile( $sub_path, 'xenofile.pl' ) || -f File::Spec->catfile( $sub_path, "$sub.pl" ) ) {
                                $seen{$sub} = true;
                            }
                        }
                    }
                    closedir $sdh;
                }
            }
        };
        $scan_dir->($_) for $self->local_dirs;
        $scan_dir->($_) for $self->_repo_xenofile_roots(%opts);
        my @names = sort keys %seen;
        return @names;
    }
    my sub compile_search_re ($pattern) {
        return $pattern if ref($pattern) eq 'Regexp';
        my $s = $pattern // '';
        return qr// if $s eq '';
        if ( $s =~ /[*?]/ ) {
            my $re = '';
            for my $ch ( split //, $s ) {
                if    ( $ch eq '*' ) { $re .= '.*' }
                elsif ( $ch eq '?' ) { $re .= '.' }
                else                 { $re .= quotemeta($ch) }
            }
            return qr/\A$re\z/i;
        }
        return qr/\Q$s\E/i;
    }

    method search ( $pattern, %opts ) {
        my $re = compile_search_re($pattern);
        return grep { $_ =~ $re } $self->list_names(%opts);
    }

    method search_details ( $pattern, %opts ) {
        my @names = $self->search( $pattern, %opts );
        my @out;
        for my $name (@names) {
            my $rec;
            my $ok = true;
            try { $rec = $self->load($name) } catch ($e) {
                $ok = false
            };
            if ( $ok && defined $rec ) {
                my @vers = $rec->available_versions;
                my $latest;
                if (@vers) {
                    my @parsed = grep {defined} map {
                        eval { Xeno::Version->parse($_) }
                    } @vers;
                    if (@parsed) {
                        my @stable = grep { !$_->is_prerelease } @parsed;
                        my @pool   = @stable ? @stable : @parsed;
                        $latest = ( sort { Xeno::Version::compare( $b, $a ) } @pool )[0]->raw;
                    }
                    else {
                        $latest = $vers[0];
                    }
                }
                push @out,
                    {
                    name        => $rec->name // $name,
                    version     => $latest,
                    description => $rec->description,
                    homepage    => $rec->homepage,
                    provider    => 'xeno',
                    repo        => 'local'
                    };
            }
            else {
                push @out, { name => $name, version => undef, description => undef, provider => 'xeno', repo => 'local' };
            }
        }
        return @out;
    }
};
#
1;
