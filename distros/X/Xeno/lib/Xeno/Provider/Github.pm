use v5.40;
use experimental qw[class builtin];
#
class Xeno::Provider::Github v0.0.3 : isa(Xeno::Provider) {
    use File::Basename qw[basename];
    use File::Copy qw[copy];
    use File::Path qw[make_path remove_tree];
    use File::Spec;
    use Xeno::ABI;
    use Xeno::Receipt;
    use Xeno::Spec;
    use Xeno::Store;
    use Xeno::Util;
    use Xeno::Version;
    #
    field $token : param = undef;
    ADJUST {
        $token //= $ENV{GITHUB_TOKEN} // $ENV{GH_TOKEN};
    }
    #
    method id ()             {'github'}
    method supports_cross () {true}
    method available ()      {true}
    my sub api_headers ($token) {
        my %h = ( Accept => 'application/vnd.github.v3+json' );
        $h{Authorization} = "Bearer $token" if defined $token && $token ne '';
        return \%h;
    }

    method score_asset ( $fname, $abi ) {
        my $name = lc( $fname // '' );
        my $os   = $abi->os   // '';
        my $arch = $abi->arch // 'x86_64';
        my $crt  = $abi->libc // '';
        return -1 if $name =~ /\.(?:sha\d*|md5|asc|sig|pem|txt|sbom|json|msi|msix|deb|rpm|pkg|dmg)\z/i;
        return -1 if $name =~ /(?<![A-Za-z0-9])(?:source|src)(?![A-Za-z0-9])/i && $name !~ /(?<![A-Za-z0-9])(?:bin|binary)(?![A-Za-z0-9])/i;
        my $score = 0;
        if ( $os eq 'windows' ) {
            return -1 if $name =~ /(?<![A-Za-z0-9])(?:linux|darwin|macos|osx|freebsd|android|ios)(?![A-Za-z0-9])/i;
            if ( $name =~ /(?<![A-Za-z0-9])(?:win|windows|win64|win32|pc-windows|mingw(?:32|64)?)(?![A-Za-z0-9])/i || $name =~ /\.exe\z/i ) {
                $score += 40;
            }
            else {
                return -1;
            }
        }
        elsif ( $os eq 'linux' ) {
            return -1 if $name =~ /(?<![A-Za-z0-9])(?:win|windows|darwin|macos|osx|freebsd|android|ios)(?![A-Za-z0-9])/i;
            if ( $name =~ /(?<![A-Za-z0-9])(?:linux|unknown-linux)(?![A-Za-z0-9])/i ) {
                $score += 40;
            }
            else {
                return -1;
            }
        }
        elsif ( $os =~ /\A(?:macosx|darwin)\z/ ) {
            return -1 if $name =~ /(?<![A-Za-z0-9])(?:win|windows|linux|freebsd|android)(?![A-Za-z0-9])/i;
            if ( $name =~ /(?<![A-Za-z0-9])(?:darwin|macos|osx|apple-darwin)(?![A-Za-z0-9])/i ) {
                $score += 40;
            }
            else {
                return -1;
            }
        }
        elsif ( $abi->is_bsd ) {
            return -1 if $name =~ /(?<![A-Za-z0-9])(?:win|windows|darwin|macos|osx|linux|android|ios)(?![A-Za-z0-9])/i;
            if ( $name =~ /(?<![A-Za-z0-9])(?:bsd|\Q$os\E)(?![A-Za-z0-9])/i ) {
                $score += 40;
            }
            else {
                return -1;
            }
        }
        else {
            return -1 if $name =~ /(?<![A-Za-z0-9])(?:win|windows|darwin|macos|osx|linux)(?![A-Za-z0-9])/i;
        }
        if ( $arch eq 'x64' || $arch eq 'x86_64' ) {
            return -1 if $name =~ /(?<![A-Za-z0-9])(?:aarch64|arm64|armv\d[a-z]*|i[3-6]86|x86_32|win32)(?![A-Za-z0-9])/i;
            $score += 40 if $name =~ /(?<![A-Za-z0-9])(?:x86_64|amd64|x64|win64|64[-_]?bit|universal)(?![A-Za-z0-9])/i;
        }
        elsif ( $arch eq 'a64' || $arch eq 'arm64' ) {
            return -1 if $name =~ /(?<![A-Za-z0-9])(?:x86_64|amd64|x64|i[3-6]86|x86_32|x86|win32)(?![A-Za-z0-9])/i;
            $score += 40 if $name =~ /(?<![A-Za-z0-9])(?:arm64|aarch64|universal)(?![A-Za-z0-9])/i;
        }
        elsif ( $arch eq 'x86' ) {
            return -1 if $name =~ /(?<![A-Za-z0-9])(?:x86_64|amd64|x64|win64|arm64|aarch64)(?![A-Za-z0-9])/i;
            $score += 40 if $name =~ /(?<![A-Za-z0-9])(?:i[3-6]86|x86|32[-_]?bit|win32)(?![A-Za-z0-9])/i;
        }
        if ( $name =~ /\.(?:tar\.gz|tgz|zip|tar\.xz|tar\.bz2|7z)\z/i ) {
            $score += 15;
            $score += 5 if $os eq 'windows' && $name =~ /\.zip\z/i;
            $score += 5 if $os ne 'windows' && $name =~ /\.(?:tar\.gz|tgz)\z/i;
        }
        elsif ( $name =~ /\.exe\z/i || $name !~ /\./ ) {
            $score += 10;
        }
        if ( $crt eq 'musl' ) {
            $score += 10 if $name =~ /musl/i;
            $score -= 10 if $name =~ /gnu/i;
        }
        elsif ( $crt eq 'gnu' ) {
            $score += 10 if $name =~ /gnu/i;
            $score -= 10 if $name =~ /musl/i;
        }
        elsif ( $crt eq 'msvc' ) {
            $score += 10 if $name =~ /msvc/i;
            $score -= 5  if $name =~ /(?:gnu|mingw)/i;
        }
        elsif ( $crt eq 'mingw' || $crt eq 'ucrt' || $crt eq 'msvcrt' ) {
            $score += 10 if $name =~ /(?:gnu|mingw)/i;
            $score -= 5  if $name =~ /msvc/i;
        }
        $score -= 5 if $name =~ /(?<![a-z0-9])(?:profile|baseline|debug)(?![a-z0-9])/i;
        return $score;
    }
    my sub clean_tag_version ($tag) {
        return undef unless defined $tag && $tag =~ /\S/;
        my $v = $tag;
        $v =~ s/\A[^\d]*//;
        return $v =~ /\A\d/ ? $v : $tag;
    }

    method _fetch_releases ($repo) {
        my $url      = "https://api.github.com/repos/$repo/releases";
        my $releases = $self->get_json( $url, headers => api_headers($token), die_on_error => true );
        die "Unexpected GitHub API response for '$repo'\n" unless ref($releases) eq 'ARRAY';
        return $releases;
    }

    method info ( $spec, %opts ) {
        $spec = Xeno::Spec->parse($spec) unless $spec isa Xeno::Spec;
        my $repo = $spec->name;
        die "github:: provider expects 'owner/repo' (got '$repo')\n" unless $repo =~ m{\A[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+\z};
        my ($owner) = split m{/}, $repo, 2;
        my $abi     = $opts{abi} // Xeno::ABI->host_abi;
        $abi = Xeno::ABI->parse($abi) unless $abi isa Xeno::ABI;
        my $releases = $self->_fetch_releases($repo);
        return undef unless $releases->@*;
        my @matched;

        for my $rel ( $releases->@* ) {
            next if $rel->{draft};
            my $tag = $rel->{tag_name} // next;
            my $ver = clean_tag_version($tag);
            next unless defined $ver;
            if ( !$spec->has_version || $spec->matches_version($ver) ) {
                my $is_pre = $rel->{prerelease} ? true : ( eval { Xeno::Version->parse($ver)->is_prerelease } // false );
                push @matched, { release => $rel, version => $ver, is_pre => $is_pre };
            }
        }
        return undef unless @matched;
        if ( !$spec->has_version ) {
            my @stable = grep { !$_->{is_pre} } @matched;
            @matched = @stable if @stable;
        }
        @matched = sort {
            ( eval { Xeno::Version::compare( $b->{version}, $a->{version} ) } // 0 )
        } @matched;
        for my $m (@matched) {
            my $rel    = $m->{release};
            my $ver    = $m->{version};
            my $assets = $rel->{assets} // [];
            next unless @$assets;
            my ( $best_asset, $best_score ) = ( undef, -1 );
            for my $ast (@$assets) {
                my $score = $self->score_asset( $ast->{name}, $abi );
                if ( $score > $best_score ) {
                    ( $best_asset, $best_score ) = ( $ast, $score );
                }
            }
            next unless $best_score > 0 && defined $best_asset;
            return Xeno::Receipt->new(
                name        => $repo,
                version     => $ver,
                kind        => 'binary',
                source      => 'sandbox',
                provider    => $self->id,
                abi_key     => $abi->abi_key('binary'),
                description => $rel->{name}     // $rel->{body},
                homepage    => $rel->{html_url} // "https://github.com/$repo",
                authors     => [$owner],
                metadata    => { asset_name => $best_asset->{name}, asset_url => $best_asset->{browser_download_url} }
            );
        }
        return undef;
    }

    method _collect_binaries ( $root, $short, $stage_bin, $seen = {} ) {
        return unless defined $root && -d $root;
        opendir my $dh, $root or return;
        my @entries = grep { $_ ne '.' && $_ ne '..' } readdir $dh;
        closedir $dh;
        for my $e (@entries) {
            my $p = File::Spec->catfile( $root, $e );
            if ( -d $p ) {
                next if $e eq '.' || $e eq '..';
                $self->_collect_binaries( $p, $short, $stage_bin, $seen );
                next;
            }
            next unless -f $p;
            my $is_exec = ( $e =~ /\.(?:exe|com|bat|cmd)\z/i ) || -x $p || $e eq $short || $e eq "$short.exe";
            my $is_lib  = $e =~ /\.(?:dll|so(?:\.\d+)*|dylib)\z/i;
            next unless $is_exec || $is_lib;
            my $dst = File::Spec->catfile( $stage_bin, $e );
            next if $seen->{$dst}++;
            copy( $p, $dst ) or die "Failed to copy '$p' to '$dst': $!\n";

            if ( $^O ne 'MSWin32' && $is_exec ) {
                chmod( 0755, $dst ) == 1 or die "Failed to chmod '$dst': $!\n";
            }
        }
        return;
    }

    method install ( $spec, %opts ) {
        $spec = Xeno::Spec->parse($spec) unless $spec isa Xeno::Spec;
        my $repo = $spec->name;
        my $abi  = $opts{abi} // Xeno::ABI->host_abi;
        $abi = Xeno::ABI->parse($abi) unless $abi isa Xeno::ABI;
        my $info = $self->info( $spec, %opts ) // die "No compatible GitHub release asset found for '$repo' on " . $abi->os . '-' . $abi->arch . "\n";
        my $url   = $info->metadata->{asset_url}  // $info->env->{XENO_ASSET_URL}  // die "Missing GitHub asset URL for '$repo'\n";
        my $fname = $info->metadata->{asset_name} // $info->env->{XENO_ASSET_NAME} // basename($url);
        my $ver   = $info->version                // '0.0.0';
        my ( undef, $short ) = split m{/}, $repo, 2;
        return $self->install_staged(
            name        => $repo,
            version     => $ver,
            kind        => 'binary',
            abi         => $abi,
            options     => $spec->options,
            xeno_hash   => "github:$url",
            description => $info->description,
            homepage    => $info->homepage,
            license     => $info->license,
            authors     => [ $info->authors ],
            metadata    => { asset_name => $fname, asset_url => $url },
            builder     => sub ($work) {
                my $stage = $work->{stage};
                my $bin   = File::Spec->catdir( $stage, 'bin' );
                Xeno::Util::ensure_dir($bin);
                my $is_archive = $fname =~ /\.(?:tar\.gz|tgz|zip|tar\.xz|txz|tar\.bz2|tbz2?|tar|7z)\z/i;
                if ($is_archive) {
                    my $extract = File::Spec->catdir( $work->{root}, 'extract' );
                    $self->fetch->fetch_and_extract( $url, $extract, filename => $fname, strip_components => 0 );
                    my @top = do {
                        opendir my $dh, $extract or die "Cannot read extraction directory '$extract': $!\n";
                        my @e = grep { $_ ne '.' && $_ ne '..' } readdir $dh;
                        closedir $dh;
                        @e;
                    };
                    my $content_root
                        = ( @top == 1 && -d File::Spec->catdir( $extract, $top[0] ) ) ? File::Spec->catdir( $extract, $top[0] ) : $extract;
                    if ( !-d File::Spec->catdir( $content_root, 'bin' ) && $abi->is_apple ) {
                        opendir my ($adh), $content_root;
                        my @apps = $adh ? grep { /\.app\z/i && -d File::Spec->catdir( $content_root, $_, 'Contents', 'bin' ) } readdir($adh) : ();
                        closedir $adh                                                             if $adh;
                        $content_root = File::Spec->catdir( $content_root, $apps[0], 'Contents' ) if @apps == 1;
                    }
                    my $has_bin_dir     = -d File::Spec->catdir( $content_root, 'bin' );
                    my $has_runtime_dir = grep { -d File::Spec->catdir( $content_root, $_ ) } qw[core modules platforms winenv lib share];
                    my $has_root_exe    = -f File::Spec->catfile( $content_root, $short ) || -f File::Spec->catfile( $content_root, "$short.exe" );
                    if ($has_bin_dir) {
                        Xeno::Util::copy_tree( $content_root, $stage );
                        return { bin_dirs => [$bin] };
                    }
                    elsif ( $has_runtime_dir && $has_root_exe ) {
                        Xeno::Util::copy_tree( $content_root, $stage );
                        return { bin_dirs => [$stage] };
                    }
                    my %seen;
                    $self->_collect_binaries( $content_root, $short, $bin, \%seen );
                    die "GitHub asset '$fname' for '$repo' did not contain any executable or shared library\n" unless %seen;
                }
                else {
                    my $bin_name = $spec->option('bin_name') // ( $short =~ /\A(.+?)-releases\z/i ? $1 : $short );
                    my $target   = File::Spec->catfile( $bin, ( $abi->is_windows && $bin_name !~ /\.exe\z/i ) ? "$bin_name.exe" : $bin_name );
                    $self->fetch->download( $url, $target );
                    chmod 0755, $target if !$abi->is_windows;
                }
                return { bin_dirs => [$bin] };
            }
        );
    }
};
#
1;
