use v5.40;
use experimental qw[class builtin];
#
class Xeno::Recipe v0.0.3 {
    use Digest::SHA qw[sha256_hex];
    use File::Basename qw[basename dirname];
    use File::Find;
    use File::Glob qw[bsd_glob];
    use File::Spec;
    use Xeno::ABI;
    use Xeno::Fetch;
    use Xeno::Recipe::Context;
    use Xeno::Spec;
    use Xeno::Util;
    use Xeno::Version::Constraint;
    #
    field $name               : param : reader;
    field $description        : param : reader = '';
    field $homepage           : param : reader = undef;
    field $license            : param : reader = undef;
    field $authors            : param = [];
    field $kind               : param : reader = 'library';
    field $github             : param : reader = undef;
    field $git_url            : param : reader = undef;
    field $driver             : param : reader = undef;
    field $driver_args        : param : reader = undef;
    field $sourcedir          : param : reader = undef;
    field $base_name          : param : reader = undef;
    field $file_path          : param : reader = undef;
    field $xeno_hash          : param : reader = undef;
    field $schemes            : param = [];
    field $policies_spec      : param = {};
    field $options_spec       : param = {};
    field $versions_spec      : param = {};
    field $version_order      : param = [];
    field $url_aliases        : param = {};
    field $url_alias_order    : param = [];
    field $prereqs_spec       : param : reader = [];
    field $extsources_spec    : param : reader = [];
    field $patches_spec       : param = [];
    field $components_spec    : param = {};
    field $component_order    : param = [];
    field $default_components : param = [];
    field $cmake_args_spec    : param = [];
    field $syslinks_spec      : param = [];
    field $frameworks_spec    : param = [];
    field $top_cflags_spec    : param = [];
    field $top_cxxflags_spec  : param = [];
    field $top_defines_spec   : param = [];
    field $top_ldflags_spec   : param = [];
    field $top_incdirs_spec   : param = [];
    field $top_links_spec     : param = [];
    field $linkgroups_spec    : param = [];
    field $on_load_hooks      : param = [];
    field $on_component_hooks : param = {};
    field $source_hook        : param : reader = undef;
    field $download_hook      : param : reader = undef;
    field $check_hook         : param : reader = undef;
    field $fetch_hook         : param : reader = undef;
    field $prepare_hook       : param : reader = undef;
    field $configure_hook     : param : reader = undef;
    field $build_hook         : param : reader = undef;
    field $test_hook          : param : reader = undef;
    field $fail_hook          : param : reader = undef;
    #
    my $EVAL_SEQ = 0;
    our $CURRENT_DEF;
    our %_PRELOADED;
    my %VALID_KINDS       = map { $_ => true } qw[library header_only binary toolchain meta];
    my %VALID_OPT_TYPES   = map { $_ => true } qw[bool tristate enum path string];
    my %PREREQ_OPT_KEYS   = map { $_ => true } qw[when private configs opts with without version components];
    my %BUILTIN_OPT_TYPES = ( pic => 'bool', lto => 'bool', asan => 'bool', vs_runtime => 'string', runtimes => 'string' );
    ADJUST {
        die "Recipe 'name' must be a non-empty string\n" unless defined $name && $name =~ /\S/;
        die "Invalid xenofile kind '$kind'\n"            unless defined $kind && $VALID_KINDS{$kind};
        if ( defined $github && $github ne '' ) {
            $homepage //= "https://github.com/$github";
            $git_url  //= "https://github.com/$github.git";
        }
        $authors = [ ref($authors) eq 'ARRAY' ? $authors->@* : ( defined($authors) ? ($authors) : () ) ];
    }
    my sub coerce_bool ( $val, $opt_name ) {
        return true  if builtin::is_bool($val) && $val;
        return false if builtin::is_bool($val) && !$val;
        my $s = lc trim( $val // '' );
        return true  if $s =~ /\A(?:1|true|yes|on)\z/;
        return false if $s =~ /\A(?:0|false|no|off)\z/;
        die "Invalid boolean value '" . ( $val // 'undef' ) . "' for option '$opt_name'\n";
    }
    my sub coerce_tristate ( $val, $opt_name ) {
        return 'on'  if builtin::is_bool($val) && $val;
        return 'off' if builtin::is_bool($val) && !$val;
        my $s = lc trim( $val // '' );
        return 'on'   if $s =~ /\A(?:1|true|yes|on)\z/;
        return 'off'  if $s =~ /\A(?:0|false|no|off)\z/;
        return 'auto' if $s eq 'auto';
        die "Invalid tristate value '" . ( $val // 'undef' ) . "' for option '$opt_name' (expected on|off|auto)\n";
    }
    my sub eval_when ( $pred, $ctx ) {
        return true unless defined $pred;
        return $pred->($ctx) ? true : false if ref($pred) eq 'CODE';
        if ( !ref($pred) ) {
            if ( $pred =~ /\A\+(.+)\z/ ) {
                my $v = $ctx->option($1);
                return defined($v) && ( builtin::is_bool($v) ? $v : ( $v ne 'off' && $v ne '0' && $v ne '' ) );
            }
            if ( $pred =~ /\A-(.+)\z/ ) {
                my $v = $ctx->option($1);
                return !defined($v) || ( builtin::is_bool($v) ? !$v : ( $v eq 'off' || $v eq '0' || $v eq '' ) );
            }
            if ( $pred =~ /\A([^=]+)=(.+)\z/ ) {
                my ( $k, $want ) = ( trim($1), trim($2) );
                my $got = $ctx->option($k);
                return defined($got) && "$got" eq $want;
            }
            die "Invalid string 'when' predicate '$pred'\n";
        }
        die "Invalid 'when' predicate (expected CODE, HASH ref, or option string)\n" unless ref($pred) eq 'HASH';
        if ( defined( my $plat_spec = $pred->{plat} // $pred->{os} ) ) {
            my @plats = ref($plat_spec) eq 'ARRAY' ? $plat_spec->@* : ($plat_spec);
            return false unless $ctx->is_plat(@plats);
        }
        if ( defined $pred->{arch} ) {
            my @archs = ref( $pred->{arch} ) eq 'ARRAY' ? $pred->{arch}->@* : ( $pred->{arch} );
            return false unless $ctx->is_arch(@archs);
        }
        if ( defined $pred->{host} ) {
            my @hosts = ref( $pred->{host} ) eq 'ARRAY' ? $pred->{host}->@* : ( $pred->{host} );
            return false unless $ctx->host_abi->is_plat(@hosts);
        }
        if ( defined $pred->{host_arch} ) {
            my @harchs = ref( $pred->{host_arch} ) eq 'ARRAY' ? $pred->{host_arch}->@* : ( $pred->{host_arch} );
            return false unless $ctx->host_abi->is_arch(@harchs);
        }
        if ( defined $pred->{subhost} ) {
            my @sh = ref( $pred->{subhost} ) eq 'ARRAY' ? $pred->{subhost}->@* : ( $pred->{subhost} );
            return false unless $ctx->is_subhost(@sh);
        }
        if ( defined $pred->{cross} ) {
            return false if !!$ctx->is_cross != !!$pred->{cross};
        }
        if ( defined $pred->{libc} ) {
            my @libcs = ref( $pred->{libc} ) eq 'ARRAY' ? $pred->{libc}->@* : ( $pred->{libc} );
            return false unless grep { lc($_) eq $ctx->abi->libc } @libcs;
        }
        if ( defined $pred->{linkage} ) {
            return false unless lc( $pred->{linkage} ) eq ( $ctx->is_shared ? 'shared' : 'static' );
        }
        if ( defined $pred->{version} ) {
            my $ver = $ctx->version;
            return false unless defined $ver && $ver ne '';
            my $vc = $pred->{version} isa Xeno::Version::Constraint ? $pred->{version} : Xeno::Version::Constraint->parse( $pred->{version} );
            return false unless eval { $vc->satisfies($ver) };
        }
        if ( my $opts = $pred->{option} // $pred->{options} ) {
            for my ( $k, $want )( $opts->%* ) {
                my $got = $ctx->option($k);
                return false if !defined($got) || "$got" ne "$want";
            }
        }
        return true;
    }
    my sub looks_like_git_url ($u) {
        return false unless defined $u && !ref($u);
        return true if $u =~ m{\Agit(?:[+][a-z0-9_-]+)?://}i || $u =~ m{\.git\z}i || $u =~ m{\Agit@[^:]+:}i;
        return false;
    }
    my sub _patch_dir_digest ($dir) {
        my @entries;
        File::Find::find(
            {   no_chdir => 1,
                wanted   => sub {
                    return unless -f $File::Find::name;
                    my $rel = File::Spec->abs2rel( $File::Find::name, $dir );
                    $rel =~ s{\\}{/}g;
                    push @entries, $rel . "\0" . sha256_hex( Xeno::Util::read_bytes($File::Find::name) );
                }
            },
            $dir
        );
        return sha256_hex( join( "\n", sort @entries ) );
    }
    my sub _looks_like_url ($s) {
        return defined($s) && !ref($s) && $s =~ m{\A(?:https?|ftp|file)://}i;
    }
    my sub _patch_specs_from (@list) {
        my @out;
        my $i = 0;
        while ( $i < @list ) {
            my $e = $list[$i];
            if ( ref($e) eq 'ARRAY' ) {
                push @out, _patch_specs_from( $e->@* );
                $i++;
                next;
            }
            if ( ref($e) eq 'HASH' ) {
                push @out, { $e->%* };
                $i++;
                next;
            }
            if ( defined $e && !ref($e) && $e =~ /\S/ ) {
                my %p = _looks_like_url($e) ? ( url => $e ) : ( path => $e );
                if ( $i + 1 < @list && defined $list[ $i + 1 ] && !ref( $list[ $i + 1 ] ) && $list[ $i + 1 ] =~ /\A[0-9a-fA-F]{64}\z/ ) {
                    $p{sha256} = $list[ ++$i ];
                }
                push @out, \%p;
            }
            $i++;
        }
        return @out;
    }
    my sub _finalize_patch_meta ( $p, $xenofile_name = '?' ) {
        return if defined $p->{sha256};
        if ( defined $p->{path} ) {
            my $path = $p->{path};
            die "Patch path '$path' does not exist (xenofile '$xenofile_name')\n" unless -e $path;
            $p->{sha256} = -d $path ? _patch_dir_digest($path) : sha256_hex( Xeno::Util::read_bytes($path) );
        }
        elsif ( defined $p->{content} ) {
            $p->{sha256} = sha256_hex( $p->{content} );
        }
        return;
    }
    my sub _parse_url_args ( $url_aliases, $url_alias_order, @args ) {
        return unless @args;
        my %meta;
        if (
            ref( $args[-1] ) eq 'HASH' &&
            !exists $args[-1]{url}     &&
            !exists $args[-1]{git_url} &&
            ( exists $args[-1]{alias} ||
                exists $args[-1]{when}       ||
                exists $args[-1]{version}    ||
                exists $args[-1]{version_fn} ||
                exists $args[-1]{excludes} )
        ) {
            %meta = %{ pop @args };
        }
        while ( @args >= 2 && !ref( $args[-2] ) && defined( $args[-2] ) && $args[-2] =~ /\A(?:alias|when|version|version_fn|excludes)\z/ ) {
            my $v = pop @args;
            my $k = pop @args;
            $meta{$k} = $v;
        }
        my $wrap = sub ($item) {
            return $item
                unless ref($item) eq 'HASH'  ||
                defined( $meta{when} )       ||
                defined( $meta{version} )    ||
                defined( $meta{version_fn} ) ||
                defined( $meta{excludes} );
            my %h = ref($item) eq 'HASH' ? %$item : ( url => $item );
            $h{when}       //= $meta{when}                         if defined $meta{when};
            $h{version_fn} //= delete $h{version}                  if exists $h{version};
            $h{version_fn} //= $meta{version_fn} // $meta{version} if defined( $meta{version_fn} ) || defined( $meta{version} );
            $h{excludes}   //= $meta{excludes}                     if defined $meta{excludes};
            return \%h;
        };
        if ( defined $meta{alias} ) {
            my $al = $meta{alias};
            push @$url_alias_order,        $al unless exists $url_aliases->{$al};
            push @{ $url_aliases->{$al} }, map { $wrap->($_) } @args;
            return;
        }
        if ( @args >= 2 &&
            !ref( $args[0] )   &&
            $args[0] !~ m{://} &&
            ( ref( $args[1] ) =~ /\A(?:ARRAY|HASH|CODE)\z/ || ( defined( $args[1] ) && $args[1] =~ m{://|git@} ) ) ) {
            die "Aliased add_urls(...) expects key => value pairs\n" unless @args % 2 == 0;
            for ( my $i = 0; $i < @args; $i += 2 ) {
                my ( $al, $val ) = ( $args[$i], $args[ $i + 1 ] );
                my @list = ref($val) eq 'ARRAY' ? @$val : ($val);
                push @$url_alias_order,        $al unless exists $url_aliases->{$al};
                push @{ $url_aliases->{$al} }, map { $wrap->($_) } @list;
            }
        }
        else {
            for my $item (@args) {
                my $wrapped = $wrap->($item);
                my $al      = ( ref($wrapped) eq 'HASH' && defined( $wrapped->{alias} ) ) ? delete $wrapped->{alias} : 'default';
                push @$url_alias_order,        $al unless exists $url_aliases->{$al};
                push @{ $url_aliases->{$al} }, $wrapped;
            }
        }
    }
    my sub _parse_version_args ( $versions, $version_order, @args ) {
        my $ver_when;
        if ( @args && ref( $args[0] ) eq 'HASH' && exists $args[0]{when} && scalar( keys $args[0]->%* ) == 1 ) {
            $ver_when = ( shift @args )->{when};
        }
        elsif ( @args >= 4 && !ref( $args[-2] ) && defined( $args[-2] ) && $args[-2] eq 'when' ) {
            $ver_when = pop @args;
            pop @args;
        }
        my ( $ver_key, $src_spec ) = @args[ 0, 1 ];
        if ( @args >= 4 && @args % 2 == 0 && !ref($ver_key) && defined($src_spec) && !ref($src_spec) ) {
            my $bulk = 1;
            for ( my $i = 1; $i < @args; $i += 2 ) {
                if ( !defined $args[$i] || ref( $args[$i] ) || $args[$i] !~ /\A[0-9a-fA-F]{64}\z/ ) {
                    $bulk = 0;
                    last;
                }
            }
            if ($bulk) {
                for ( my $i = 0; $i < @args; $i += 2 ) {
                    __SUB__->( $versions, $version_order, ( defined $ver_when ? ( { when => $ver_when } ) : () ), $args[$i], $args[ $i + 1 ] );
                }
                return;
            }
        }
        my ( $alias, $ver ) = ( "$ver_key" =~ /\A([A-Za-z_][A-Za-z0-9_-]*):(.+)\z/ ) ? ( $1, $2 ) : ( 'default', $ver_key );
        if ( !exists $versions->{$ver} ) {
            push @$version_order, $ver;
            $versions->{$ver} = { entries => {}, order => [] };
        }
        my $bucket = $versions->{$ver};
        push @{ $bucket->{order} }, $alias unless exists $bucket->{entries}{$alias};
        if ( defined $ver_when ) {
            my $entry = ref($src_spec) eq 'HASH' ? { %$src_spec, when => $ver_when } : { _raw => $src_spec, when => $ver_when };
            push @{ $bucket->{entries}{$alias} }, $entry;
        }
        else {
            push @{ $bucket->{entries}{$alias} }, $src_spec;
        }
    }

    sub shard_for ( $class, $pkg_name ) {
        die "Package name must be non-empty\n" unless defined $pkg_name && $pkg_name =~ /\S/;
        my $clean = trim($pkg_name);
        die "Unsafe package name '$pkg_name'\n" if $clean =~ /(?:\.\.|[\\\/]|\0)/;
        my $ch = lc substr( $clean, 0, 1 );
        return $ch =~ /\A[a-z0-9]\z/ ? $ch : '_';
    }

    sub default_repo_dir ($class) {
        return File::Spec->catdir( Xeno::Util::default_cache_dir(), 'repos', 'default' );
    }

    sub sync_repo ( $class, %opts ) {
        require Xeno::Repo;
        my $repo_dir = $opts{repo_dir} // $class->default_repo_dir;
        my $url      = $opts{url} // $ENV{XENO_REPO_URL} // 'https://github.com/xenofiles/packages.git';
        my $repo     = Xeno::Repo->new( repos => [ { name => 'default', url => $url } ] );
        $repo->sync_repo( { name => 'default', url => $url }, %opts, update => true );
        return $repo_dir;
    }

    sub find_xenofile ( $class, $pkg_name, %opts ) {
        if ( exists $_PRELOADED{$pkg_name} && defined( my $p = $_PRELOADED{$pkg_name}->file_path ) ) {
            return $p if -f $p;
        }
        my $shard = $class->shard_for($pkg_name);
        my @candidates;
        my $push_base = sub ($base) {

            # Canonical package-dir layout (xrepo-style): <base>/<shard>/<name>/xenofile.pl
            push @candidates, File::Spec->catfile( $base, $shard, $pkg_name, 'xenofile.pl' );
            push @candidates, File::Spec->catfile( $base, $shard, $pkg_name, "$pkg_name.pl" );

            # Flat layout
            for my $ext (qw[pl pm]) {
                push @candidates, File::Spec->catfile( $base, $shard, "$pkg_name.$ext" );
                push @candidates, File::Spec->catfile( $base, "$pkg_name.$ext" );
            }
        };
        if ( $opts{dist} ) {
            my @dist_roots = $opts{dist_dirs} ? $opts{dist_dirs}->@* : grep { defined $_ && $_ ne '' } ( $ENV{XENO_DIST_DIR}, '.' );
            for my $root (@dist_roots) {
                $push_base->( File::Spec->catdir( $root, 'xenofiles' ) );
                $push_base->( File::Spec->catdir( $root, 'share', 'xenofiles' ) );
            }
            if ( $opts{dist_xeno_dirs} ) {
                for my $base ( $opts{dist_xeno_dirs}->@* ) { $push_base->($base) }
            }
        }
        else {
            my @local_dirs = $opts{xeno_dirs} ? $opts{xeno_dirs}->@* : ();
            if ( !@local_dirs ) {
                if ( defined $ENV{XENO_RECIPES} && $ENV{XENO_RECIPES} ne '' ) {
                    my $sep = Xeno::Util::is_windows_os($^O) ? ';' : ':';
                    push @local_dirs, grep { $_ ne '' } split /\Q$sep\E/, $ENV{XENO_RECIPES};
                }
                push @local_dirs, File::Spec->catdir( '.', 'xenofiles' );
            }
            for my $dir (@local_dirs) { $push_base->($dir) }
            my $repo_dir = exists $opts{repo_dir} ? $opts{repo_dir} : $class->default_repo_dir;
            if ( defined $repo_dir && $repo_dir ne '' ) {
                $push_base->( File::Spec->catdir( $repo_dir, 'xenofiles' ) );
                $push_base->($repo_dir);
            }
        }
        for my $p (@candidates) { return $p if -f $p; }
        return undef;
    }

    method _clone_def () {
        return {
            name        => $name,
            description => $description,
            homepage    => $homepage,
            license     => $license,
            authors     => [ $authors->@* ],
            kind        => $kind,
            github      => $github,
            git_url     => $git_url,
            driver      => $driver,
            driver_args => $driver_args,
            sourcedir   => $sourcedir,
            schemes     => [ $schemes->@* ],
            policies    => +{ $policies_spec->%* },
            options     => +{ map { $_ => +{ $options_spec->{$_}->%* } } keys $options_spec->%* },
            versions    => +{
                map {
                    my $b = $versions_spec->{$_};
                    $_ => { order => [ $b->{order}->@* ], entries => +{ map { $_ => [ $b->{entries}{$_}->@* ] } keys $b->{entries}->%* } }
                } keys $versions_spec->%*
            },
            version_order      => [ $version_order->@* ],
            url_aliases        => +{ map { $_ => [ $url_aliases->{$_}->@* ] } keys $url_aliases->%* },
            url_alias_order    => [ $url_alias_order->@* ],
            prereqs            => [ $prereqs_spec->@* ],
            extsources         => [ $extsources_spec->@* ],
            patches            => [ $patches_spec->@* ],
            components         => $self->components_spec,
            component_order    => [ $component_order->@* ],
            default_components => [ $default_components->@* ],
            cmake_args         => [ $cmake_args_spec->@* ],
            syslinks           => [ $syslinks_spec->@* ],
            frameworks         => [ $frameworks_spec->@* ],
            top_cflags         => [ $top_cflags_spec->@* ],
            top_cxxflags       => [ $top_cxxflags_spec->@* ],
            top_defines        => [ $top_defines_spec->@* ],
            top_ldflags        => [ $top_ldflags_spec->@* ],
            top_incdirs        => [ $top_incdirs_spec->@* ],
            top_links          => [ $top_links_spec->@* ],
            linkgroups         => [ $linkgroups_spec->@* ],
            on_load            => [ $on_load_hooks->@* ],
            on_component       => +{ $on_component_hooks->%* },
            source_hook        => $source_hook,
            download_hook      => $download_hook,
            check_hook         => $check_hook,
            fetch_hook         => $fetch_hook,
            prepare_hook       => $prepare_hook,
            configure_hook     => $configure_hook,
            build_hook         => $build_hook,
            test_hook          => $test_hook,
            fail_hook          => $fail_hook
        };
    }

    sub new_default_def ( $class, $default_name ) {
        return {
            name               => $default_name,
            description        => '',
            authors            => [],
            homepage           => undef,
            license            => undef,
            kind               => 'library',
            schemes            => [],
            policies           => {},
            options            => {},
            versions           => {},
            version_order      => [],
            url_aliases        => {},
            url_alias_order    => [],
            prereqs            => [],
            extsources         => [],
            patches            => [],
            components         => {},
            component_order    => [],
            default_components => [],
            cmake_args         => [],
            syslinks           => [],
            frameworks         => [],
            top_cflags         => [],
            top_cxxflags       => [],
            top_defines        => [],
            top_ldflags        => [],
            top_incdirs        => [],
            top_links          => [],
            linkgroups         => [],
            on_load            => [],
            on_component       => {}
        };
    }

    sub install_dsl ( $class, $pkg, $xenofile_base_dir ) {
        my $add_version;
        {
            no strict 'refs';
            no warnings 'redefine';
            *{"${pkg}::name"}        = sub ( $v = undef ) { $CURRENT_DEF->{name}        = $v if defined $v; $CURRENT_DEF->{name} };
            *{"${pkg}::description"} = sub ( $v = undef ) { $CURRENT_DEF->{description} = $v if defined $v; $CURRENT_DEF->{description} };
            *{"${pkg}::homepage"}    = sub ( $v = undef ) { $CURRENT_DEF->{homepage}    = $v if defined $v; $CURRENT_DEF->{homepage} };
            *{"${pkg}::license"}     = sub ( $v = undef ) { $CURRENT_DEF->{license}     = $v if defined $v; $CURRENT_DEF->{license} };
            *{"${pkg}::authors"}     = sub (@vals) {
                push @{ $CURRENT_DEF->{authors} }, map { ref($_) eq 'ARRAY' ? @$_ : $_ } @vals if @vals;
                return @{ $CURRENT_DEF->{authors} };
            };
            *{"${pkg}::author"}         = *{"${pkg}::authors"};
            *{"${pkg}::kind"}           = sub ( $v = undef ) { $CURRENT_DEF->{kind}      = $v if defined $v; $CURRENT_DEF->{kind} };
            *{"${pkg}::github"}         = sub ( $v = undef ) { $CURRENT_DEF->{github}    = $v if defined $v; $CURRENT_DEF->{github} };
            *{"${pkg}::git_url"}        = sub ( $v = undef ) { $CURRENT_DEF->{git_url}   = $v if defined $v; $CURRENT_DEF->{git_url} };
            *{"${pkg}::set_sourcedir"}  = sub ( $d = undef ) { $CURRENT_DEF->{sourcedir} = $d if defined $d; $CURRENT_DEF->{sourcedir} };
            *{"${pkg}::set_policy"}     = sub ( $k,  $v = true ) { $CURRENT_DEF->{policies}{$k} = $v };
            *{"${pkg}::github_release"} = sub ( $fn, %o ) { return { github_release => $fn, %o } };
            *{"${pkg}::github_archive"} = sub (%o) { return { github_archive => ( $o{tag} // '$(version)' ), strip_components => 1, %o } };
            *{"${pkg}::driver"}         = sub ( $d = undef, @args ) {
                return $CURRENT_DEF->{driver} unless defined $d;
                $CURRENT_DEF->{driver}      = $d;
                $CURRENT_DEF->{driver_args} = @args == 1 ? $args[0] : \@args if @args;
            };
            *{"${pkg}::add_schemes"} = sub (@s) {
                push @{ $CURRENT_DEF->{schemes} }, @s;
                $CURRENT_DEF->{options}{scheme}
                    //= { type => 'enum', values => [ @{ $CURRENT_DEF->{schemes} } ], default => $CURRENT_DEF->{schemes}[0] }
                    if @{ $CURRENT_DEF->{schemes} };
            };
            *{"${pkg}::set_base"} = sub ($base_pkg) {
                die "set_base expects a package name\n" unless defined $base_pkg && $base_pkg =~ /\S/;
                my $base_path = $class->find_xenofile( $base_pkg, xeno_dirs => [$xenofile_base_dir], repo_dir => '' )
                    // $class->find_xenofile($base_pkg);
                die "Base xenofile '$base_pkg' not found for '" . ( $CURRENT_DEF->{name} // '?' ) . "'\n" unless defined $base_path;
                my $b = $class->load_file($base_path)->_clone_def;
                $CURRENT_DEF->{base_name} = $base_pkg;
                $CURRENT_DEF->{description} ||= $b->{description};
                $CURRENT_DEF->{homepage} //= $b->{homepage};
                $CURRENT_DEF->{license}  //= $b->{license};
                $CURRENT_DEF->{kind} = $b->{kind} if $CURRENT_DEF->{kind} eq 'library' && $b->{kind} ne 'library';
                $CURRENT_DEF->{github}      //= $b->{github};
                $CURRENT_DEF->{git_url}     //= $b->{git_url};
                $CURRENT_DEF->{driver}      //= $b->{driver};
                $CURRENT_DEF->{driver_args} //= $b->{driver_args};
                $CURRENT_DEF->{sourcedir}   //= $b->{sourcedir};
                $CURRENT_DEF->{authors}  = [ $b->{authors}->@*, $CURRENT_DEF->{authors}->@* ];
                $CURRENT_DEF->{policies} = +{ $b->{policies}->%*, $CURRENT_DEF->{policies}->%* };
                $CURRENT_DEF->{options}{$_} //= $b->{options}{$_} for keys $b->{options}->%*;

                for my $v ( $b->{version_order}->@* ) {
                    if ( !exists $CURRENT_DEF->{versions}{$v} ) {
                        push @{ $CURRENT_DEF->{version_order} }, $v;
                        $CURRENT_DEF->{versions}{$v} = $b->{versions}{$v};
                    }
                }
                for my $al ( $b->{url_alias_order}->@* ) {
                    push @{ $CURRENT_DEF->{url_alias_order} }, $al unless exists $CURRENT_DEF->{url_aliases}{$al};
                    unshift @{ $CURRENT_DEF->{url_aliases}{$al} }, $b->{url_aliases}{$al}->@*;
                }
                for my $k (
                    qw[prereqs extsources patches cmake_args syslinks frameworks top_cflags top_cxxflags top_defines top_ldflags top_incdirs top_links linkgroups on_load]
                ) {
                    unshift @{ $CURRENT_DEF->{$k} }, $b->{$k}->@*;
                }
                my @inherited_comps = grep { !exists $CURRENT_DEF->{components}{$_} } $b->{component_order}->@*;
                $CURRENT_DEF->{components}{$_} //= $b->{components}{$_} for $b->{component_order}->@*;
                unshift @{ $CURRENT_DEF->{component_order} }, @inherited_comps;
                $CURRENT_DEF->{default_components} = [ $b->{default_components}->@* ]
                    if !@{ $CURRENT_DEF->{default_components} } && @{ $b->{default_components} };
                $CURRENT_DEF->{schemes} = [ $b->{schemes}->@* ] if !@{ $CURRENT_DEF->{schemes} } && @{ $b->{schemes} };
                $CURRENT_DEF->{on_component}{$_} //= $b->{on_component}{$_} for keys $b->{on_component}->%*;
                $CURRENT_DEF->{$_} //= $b->{$_}
                    for qw[source_hook download_hook check_hook fetch_hook prepare_hook configure_hook build_hook test_hook fail_hook];
            };
            *{"${pkg}::add_urls"} = sub (@args) {
                _parse_url_args( $CURRENT_DEF->{url_aliases}, $CURRENT_DEF->{url_alias_order}, @args );
            };
            my $add_configs = sub ( $opt_name, @rest ) {
                my $opt_when;
                if ( @rest >= 2 && !ref( $rest[-2] ) && defined( $rest[-2] ) && $rest[-2] eq 'when' ) {
                    $opt_when = pop @rest;
                    pop @rest;
                }
                my $norm;
                if ( @rest == 0 ) {
                    $norm = { type => 'bool', default => false };
                }
                elsif ( @rest == 1 && ref( $rest[0] ) eq 'HASH' ) {
                    $norm = { %{ $rest[0] } };
                }
                elsif ( @rest == 1 ) {
                    $norm = { type => builtin::is_bool( $rest[0] ) ? 'bool' : 'string', default => $rest[0] };
                }
                else {
                    $norm = {@rest};
                }
                $norm->{description} //= $norm->{desc} if defined $norm->{desc};
                $norm->{when}        //= $opt_when     if defined $opt_when;
                $norm->{type}        //= builtin::is_bool( $norm->{default} ) ? 'bool' : 'string';
                die "Invalid option type '$norm->{type}' for '$opt_name'\n" unless $VALID_OPT_TYPES{ $norm->{type} };
                $CURRENT_DEF->{options}{$opt_name} = $norm;
            };
            *{"${pkg}::add_configs"} = $add_configs;
            *{"${pkg}::add_config"}  = $add_configs;
            my $add_version = sub (@args) {
                _parse_version_args( $CURRENT_DEF->{versions}, $CURRENT_DEF->{version_order}, @args );
            };
            *{"${pkg}::add_version"}      = $add_version;
            *{"${pkg}::add_versions"}     = $add_version;
            *{"${pkg}::add_versionfiles"} = sub (@args) {
                my $vf_when;
                if ( @args >= 2 && !ref( $args[-2] ) && defined( $args[-2] ) && $args[-2] eq 'when' ) {
                    $vf_when = pop @args;
                    pop @args;
                }
                for my $vf (@args) {
                    my $vpath = File::Spec->file_name_is_absolute($vf) ? $vf : File::Spec->catfile( $xenofile_base_dir, $vf );
                    die "Version file '$vpath' does not exist (xenofile '" . ( $CURRENT_DEF->{name} // '?' ) . "')\n" unless -f $vpath;
                    my $txt = Xeno::Util::read_text($vpath);
                    for my $line ( split /\r?\n/, $txt ) {
                        $line =~ s/#.*\z//;
                        $line = trim($line);
                        next if $line eq '';
                        my ( $ver, $hash ) = split /\s+/, $line, 2;
                        next unless defined $ver && defined $hash && $hash ne '';
                        $add_version->( ( defined $vf_when ? ( { when => $vf_when } ) : () ), $ver, $hash );
                    }
                }
            };
            my $make_dep_adder = sub ($ptype) {
                return sub (@args) {
                    my ( @specs, %opts );
                    while (@args) {
                        my $item = shift @args;
                        if ( ref($item) eq 'HASH' ) {
                            die "Unexpected extra arguments after option hashref in $ptype\n" if @args;
                            %opts = ( %opts, %$item );
                            last;
                        }
                        if ( !ref($item) && defined($item) && $PREREQ_OPT_KEYS{$item} ) {
                            die "Option '$item' in $ptype expects a value\n" unless @args;
                            $opts{$item} = shift @args;
                            die "Odd number of option arguments in $ptype\n" unless @args % 2 == 0;
                            while ( @args >= 2 ) {
                                my ( $k, $v ) = ( shift @args, shift @args );
                                $opts{$k} = $v;
                            }
                            last;
                        }
                        push @specs, $item;
                    }
                    for my $s (@specs) {
                        my %ov;
                        $ov{opts}       = $opts{configs} // $opts{opts} if defined( $opts{configs} ) || defined( $opts{opts} );
                        $ov{with}       = $opts{with}                   if defined $opts{with};
                        $ov{without}    = $opts{without}                if defined $opts{without};
                        $ov{version}    = $opts{version}                if defined $opts{version};
                        $ov{components} = $opts{components}             if defined $opts{components};
                        my $parsed = $s isa Xeno::Spec ? ( %ov ? $s->with_overrides(%ov) : $s ) : Xeno::Spec->parse( $s, %ov );
                        push @{ $CURRENT_DEF->{prereqs} },
                            { type => $ptype, spec => $parsed, when => $opts{when}, private => ( $opts{private} ? true : false ) };
                    }
                };
            };
            *{"${pkg}::add_deps"}       = $make_dep_adder->('requires');
            *{"${pkg}::add_tool_deps"}  = $make_dep_adder->('requires_tool');
            *{"${pkg}::add_recommends"} = $make_dep_adder->('recommends');
            *{"${pkg}::add_conflicts"}  = $make_dep_adder->('conflicts');
            *{"${pkg}::add_extsources"} = sub (@args) {
                my $when;
                if ( @args >= 2 && defined( $args[-2] ) && !ref( $args[-2] ) && $args[-2] eq 'when' ) {
                    $when = pop @args;
                    pop @args;
                }
                for my $raw (@args) {
                    my $spec = $raw isa Xeno::Spec ? $raw : Xeno::Spec->parse($raw);
                    die "add_extsources entry '$raw' must specify a provider:: prefix\n" unless $spec->has_provider;
                    push @{ $CURRENT_DEF->{extsources} }, { spec => $spec, when => $when };
                }
            };
            *{"${pkg}::add_patches"} = sub ( $ver_pat, @args ) {
                die "Patch version pattern must be non-empty\n" unless defined $ver_pat && $ver_pat =~ /\S/;
                my %opts;
                if ( @args && ref( $args[-1] ) eq 'HASH' && !grep { exists $args[-1]{$_} } qw[path url content] ) {
                    %opts = %{ pop @args };
                }
                my %known = map { $_ => 1 } qw[strip when reverse sha256 format archive subdir];
                while ( @args >= 2 && defined $args[-2] && !ref( $args[-2] ) && $known{ $args[-2] } ) {
                    my $value = pop @args;
                    my $key   = pop @args;
                    $opts{$key} = $value;
                }
                my $constraint = ( $ver_pat eq '*' ) ? undef : Xeno::Version::Constraint->parse($ver_pat);
                my @specs      = _patch_specs_from(@args);
                die "Patch directive for '$ver_pat' has no patch entries\n" unless @specs;
                for my $p (@specs) {
                    $p->{strip} //= $opts{strip} // 1;
                    $p->{when}  //= $opts{when};
                    $p->{subdir} = $opts{subdir} if !defined $p->{subdir} && defined $opts{subdir};
                    for my $flag (qw[reverse archive format]) {
                        $p->{$flag} = $opts{$flag} if !exists $p->{$flag} && defined $opts{$flag};
                    }
                    $p->{sha256} //= $opts{sha256} if defined $opts{sha256};
                    die "Patch entry requires 'url', 'path', or 'content'\n"
                        unless defined( $p->{url} ) || defined( $p->{path} ) || defined( $p->{content} );
                    push @{ $CURRENT_DEF->{patches} }, { ver_pattern => $ver_pat, constraint => $constraint, spec => $p };
                }
            };
            my $component = sub ( $cname, %spec ) {
                die "Component name must match [A-Za-z0-9._+-]+\n" unless defined $cname && $cname =~ /\A[A-Za-z0-9._+-]+\z/;
                push @{ $CURRENT_DEF->{component_order} }, $cname unless exists $CURRENT_DEF->{components}{$cname};
                $CURRENT_DEF->{components}{$cname} = {
                    name         => $cname,
                    links        => ( $spec{links}        ? [ $spec{links}->@* ]        : [] ),
                    defines      => ( $spec{defines}      ? [ $spec{defines}->@* ]      : [] ),
                    include_dirs => ( $spec{include_dirs} ? [ $spec{include_dirs}->@* ] : [] ),
                    lib_dirs     => ( $spec{lib_dirs}     ? [ $spec{lib_dirs}->@* ]     : [] ),
                    frameworks   => ( $spec{frameworks}   ? [ $spec{frameworks}->@* ]   : [] ),
                    requires     => ( $spec{requires}     ? [ $spec{requires}->@* ]     : [] ),
                    desc         => $spec{desc} // $spec{description}
                };
            };
            *{"${pkg}::add_component"}      = $component;
            *{"${pkg}::add_components"}     = $component;
            *{"${pkg}::default_components"} = sub (@names) { $CURRENT_DEF->{default_components} = [@names] };
            for my $meta_list (qw[cmake_args syslinks frameworks]) {
                my $adder = sub (@args) {
                    my $when;
                    if ( @args >= 2 && defined( $args[-2] ) && !ref( $args[-2] ) && $args[-2] eq 'when' ) {
                        $when = pop @args;
                        pop @args;
                    }
                    push @{ $CURRENT_DEF->{$meta_list} }, { items => \@args, when => $when };
                };
                my $primary = $meta_list eq 'cmake_args' ? 'add_cmake_args' : "add_$meta_list";
                *{"${pkg}::$primary"} = $adder;
            }
            my %TOP_LIST_MAP = (
                add_cflags      => 'top_cflags',
                add_cxxflags    => 'top_cxxflags',
                add_defines     => 'top_defines',
                add_ldflags     => 'top_ldflags',
                add_includedirs => 'top_incdirs',
                add_links       => 'top_links',
                add_linkgroups  => 'linkgroups',
                add_linkorders  => 'linkgroups'
            );
            for my ( $dsl_name, $slot_key )(%TOP_LIST_MAP) {
                *{"${pkg}::$dsl_name"} = sub (@args) {
                    my $when;
                    if ( @args >= 2 && defined( $args[-2] ) && !ref( $args[-2] ) && $args[-2] eq 'when' ) {
                        $when = pop @args;
                        pop @args;
                    }
                    my $items = ( $slot_key eq 'linkgroups' ) ? [ map { ref($_) eq 'ARRAY' ? $_ : [$_] } @args ] : \@args;
                    push @{ $CURRENT_DEF->{$slot_key} }, { items => $items, when => $when };
                };
            }
            *{"${pkg}::add_cxflags"} = sub (@args) {
                my $when;
                if ( @args >= 2 && defined( $args[-2] ) && !ref( $args[-2] ) && $args[-2] eq 'when' ) {
                    $when = pop @args;
                    pop @args;
                }
                push @{ $CURRENT_DEF->{top_cflags} },   { items => \@args, when => $when };
                push @{ $CURRENT_DEF->{top_cxxflags} }, { items => \@args, when => $when };
            };
            *{"${pkg}::on_load"}      = sub ($cb) { push @{ $CURRENT_DEF->{on_load} }, $cb };
            *{"${pkg}::on_component"} = sub ( $cname, $cb ) { $CURRENT_DEF->{on_component}{$cname} = $cb };
            *{"${pkg}::on_source"}    = sub ($cb) { $CURRENT_DEF->{source_hook}    = $cb };
            *{"${pkg}::on_download"}  = sub ($cb) { $CURRENT_DEF->{download_hook}  = $cb };
            *{"${pkg}::on_check"}     = sub ($cb) { $CURRENT_DEF->{check_hook}     = $cb };
            *{"${pkg}::on_fetch"}     = sub ($cb) { $CURRENT_DEF->{fetch_hook}     = $cb };
            *{"${pkg}::on_prepare"}   = sub ($cb) { $CURRENT_DEF->{prepare_hook}   = $cb };
            *{"${pkg}::on_configure"} = sub ($cb) { $CURRENT_DEF->{configure_hook} = $cb };
            *{"${pkg}::on_install"}   = sub ($cb) { $CURRENT_DEF->{build_hook}     = $cb };
            *{"${pkg}::on_test"}      = sub ($cb) { $CURRENT_DEF->{test_hook}      = $cb };
            *{"${pkg}::on_fail"}      = sub ($cb) { $CURRENT_DEF->{fail_hook}      = $cb };
        }
        return;
    }

    sub from_def( $class, $def, $path = undef, $hash = undef ) {
        return $class->new(
            name               => $def->{name},
            description        => $def->{description},
            homepage           => $def->{homepage},
            license            => $def->{license},
            authors            => ( $def->{authors} // [] ),
            kind               => $def->{kind},
            github             => $def->{github},
            git_url            => $def->{git_url},
            driver             => $def->{driver},
            driver_args        => $def->{driver_args},
            sourcedir          => $def->{sourcedir},
            base_name          => $def->{base_name},
            file_path          => $path,
            xeno_hash          => $hash,
            schemes            => $def->{schemes},
            policies_spec      => $def->{policies},
            options_spec       => $def->{options},
            versions_spec      => $def->{versions},
            version_order      => $def->{version_order},
            url_aliases        => $def->{url_aliases},
            url_alias_order    => $def->{url_alias_order},
            prereqs_spec       => $def->{prereqs},
            extsources_spec    => $def->{extsources},
            patches_spec       => $def->{patches},
            components_spec    => $def->{components},
            component_order    => $def->{component_order},
            default_components => $def->{default_components},
            cmake_args_spec    => $def->{cmake_args},
            syslinks_spec      => $def->{syslinks},
            frameworks_spec    => $def->{frameworks},
            top_cflags_spec    => $def->{top_cflags},
            top_cxxflags_spec  => $def->{top_cxxflags},
            top_defines_spec   => $def->{top_defines},
            top_ldflags_spec   => $def->{top_ldflags},
            top_incdirs_spec   => $def->{top_incdirs},
            top_links_spec     => $def->{top_links},
            linkgroups_spec    => $def->{linkgroups},
            on_load_hooks      => $def->{on_load},
            on_component_hooks => $def->{on_component},
            source_hook        => $def->{source_hook},
            download_hook      => $def->{download_hook},
            check_hook         => $def->{check_hook},
            fetch_hook         => $def->{fetch_hook},
            prepare_hook       => $def->{prepare_hook},
            configure_hook     => $def->{configure_hook},
            build_hook         => $def->{build_hook},
            test_hook          => $def->{test_hook},
            fail_hook          => $def->{fail_hook}
        );
    }

    sub load_file ( $class, $path ) {
        die "Recipe file '$path' does not exist\n" unless defined $path && -f $path;
        for my $pre ( values %_PRELOADED ) {
            return $pre if defined( $pre->file_path ) && $pre->file_path eq $path;
        }
        my $bytes          = Xeno::Util::read_bytes($path);
        my $hash           = sha256_hex($bytes);
        my $src            = Xeno::Util::read_text($path);
        my $base           = basename($path);
        my ($default_name) = $base =~ /\A(.+?)(?:\.pl)?\z/;
        if ( defined $default_name && $default_name eq 'xenofile' ) {
            my $dir = basename( dirname($path) );
            $default_name = $dir if defined $dir && $dir ne '' && $dir ne '.';
        }
        my $xenofile_base_dir = dirname($path);
        my $def               = $class->new_default_def($default_name);
        my $seq               = ++$EVAL_SEQ;
        my $pkg               = "Xeno::Recipe::_Eval::R$seq";
        $class->install_dsl( $pkg, $xenofile_base_dir );
        local $CURRENT_DEF = $def;
        ( my $esc_path = $path ) =~ s/(["\\])/\\$1/g;
        my $wrapped = "package $pkg;\nuse v5.40;\nuse experimental qw[builtin];\n#line 1 \"$esc_path\"\n$src\n;1;\n";
        my $ok      = eval $wrapped;
        die "Failed to load xenofile '$path': $@" unless $ok;
        return $class->from_def( $def, $path, $hash );
    }

    method authors () {
        return () unless defined $authors && ref($authors) eq 'ARRAY';
        return $authors->@*;
    }
    method options_spec ()        { +{ $options_spec->%* } }
    method available_versions ()  { $version_order->@* }
    method declared_versions ()   { $version_order->@* }
    method declared_components () { $component_order->@* }
    method default_components ()  { $default_components->@* }

    method components_spec () {
        +{ map { $_ => +{ $components_spec->{$_}->%* } } $component_order->@* };
    }
    method has_components () { scalar( $component_order->@* ) > 0 }

    method _effective_source_state ( $ctx = undef ) {
        if ( defined($ctx) && defined($source_hook) && !$ctx->_source_hook_ran ) {
            $ctx->_mark_source_hook_ran;
            $source_hook->($ctx);
        }
        my $has_ov = defined($ctx) && ( $ctx->_source_urls || $ctx->_source_vers || defined( $ctx->_source_dir_ov ) );
        return {
            versions        => $versions_spec,
            version_order   => $version_order,
            url_aliases     => $url_aliases,
            url_alias_order => $url_alias_order,
            sourcedir       => $sourcedir
            }
            unless $has_ov;
        my %vers = map {
            my $b = $versions_spec->{$_};
            $_ => { order => [ $b->{order}->@* ], entries => +{ map { $_ => [ $b->{entries}{$_}->@* ] } keys $b->{entries}->%* } }
        } keys $versions_spec->%*;
        my @vver = $version_order->@*;
        my @vord = $url_alias_order->@*;
        my %uals = map { $_ => [ $url_aliases->{$_}->@* ] } keys $url_aliases->%*;
        _parse_url_args( \%uals, \@vord, @$_ )     for $ctx->_source_urls;
        _parse_version_args( \%vers, \@vver, @$_ ) for $ctx->_source_vers;
        return {
            versions        => \%vers,
            version_order   => \@vver,
            url_aliases     => \%uals,
            url_alias_order => \@vord,
            sourcedir       => $ctx->_source_dir_ov // $sourcedir
        };
    }

    method _filter_url_entries ( $list, $ctx = undef ) {
        my @out;
        for my $item (@$list) {
            if ( ref($item) eq 'HASH' ) {
                next if defined($ctx) && defined( $item->{when} ) && !eval_when( $item->{when}, $ctx );
                push @out, defined($ctx) ? $item : $item->{url};
            }
            else {
                push @out, $item;
            }
        }
        return @out;
    }

    method urls ( $ctx = undef, $state = undef ) {
        my $uals = $state ? $state->{url_aliases}     : $url_aliases;
        my $uord = $state ? $state->{url_alias_order} : $url_alias_order;
        my @all;
        for my $al ( $uord->@* ) {
            push @all, $self->_filter_url_entries( $uals->{$al} // [], $ctx );
        }
        return @all;
    }

    method urls_for ( $alias = 'default', $ctx = undef, $state = undef ) {
        my $uals = $state ? $state->{url_aliases} : $url_aliases;
        return $self->_filter_url_entries( $uals->{$alias} // [], $ctx ) if exists $uals->{$alias};
        return $self->urls( $ctx, $state )                               if $alias eq 'default' || $alias eq 'archive';
        return ();
    }

    method _version_allowed_for_ctx ( $ver, $ctx, $state = undef ) {
        return true unless defined $ctx;
        my $vspec  = $state ? $state->{versions} : $versions_spec;
        my $bucket = $vspec->{$ver} // return false;
        my @entries;
        if ( ref($bucket) eq 'HASH' && exists $bucket->{entries} && exists $bucket->{order} ) {
            for my $al ( $bucket->{order}->@* ) {
                my $raw  = $bucket->{entries}{$al};
                my @list = ref($raw) eq 'ARRAY' ? map { ref($_) eq 'ARRAY' ? @$_ : $_ } @$raw : ($raw);
                push @entries, map { [ $al, $_ ] } @list;
            }
        }
        else {
            my @list = ref($bucket) eq 'ARRAY' ? @$bucket : ($bucket);
            push @entries, map { [ 'default', $_ ] } @list;
        }
        for my $pair (@entries) {
            my ( $al, $entry ) = @$pair;
            next if ref($entry) eq 'HASH' && defined( $entry->{when} ) && !eval_when( $entry->{when}, $ctx );
            if ( !ref($entry) && defined($entry) && $entry =~ /\S/ ) {
                my @unfiltered = $self->urls_for( $al, undef, $state );
                if ( !@unfiltered && $al eq 'default' ) {
                    @unfiltered = $self->urls_for( 'archive', undef, $state );
                    @unfiltered = $self->urls( undef, $state ) unless @unfiltered;
                }
                if (@unfiltered) {
                    my @filtered = $self->urls_for( $al, $ctx, $state );
                    if ( !@filtered && $al eq 'default' ) {
                        @filtered = $self->urls_for( 'archive', $ctx, $state );
                        @filtered = $self->urls( $ctx, $state ) unless @filtered;
                    }
                    next unless @filtered;
                }
            }
            return true;
        }
        return false;
    }

    method matching_versions ( $constraint = undef, $ctx = undef, $state = undef ) {
        $state //= $self->_effective_source_state($ctx);
        my @avail = grep { $self->_version_allowed_for_ctx( $_, $ctx, $state ) } $state->{version_order}->@*;
        return () unless @avail;
        if ( !defined $constraint ) {
            my $any     = Xeno::Version::Constraint->parse('*');
            my @matched = map {"$_"} grep { $any->satisfies($_) } @avail;
            @matched = @avail unless @matched;
            my @sorted = sort {
                ( eval { Xeno::Version::compare( $b, $a ) } // 0 )
            } @matched;
            return @sorted;
        }
        my $c = $constraint isa Xeno::Version::Constraint ? $constraint : Xeno::Version::Constraint->parse($constraint);
        return '#' . $c->git_ref if $c->is_ref;
        my @matched = map {"$_"} grep {
            eval { $c->satisfies($_) }
        } @avail;
        my @sorted = sort {
            ( eval { Xeno::Version::compare( $b, $a ) } // 0 )
        } @matched;
        return @sorted;
    }

    method select_version ( $constraint = undef, $ctx = undef, $state = undef ) {
        my @matched = $self->matching_versions( $constraint, $ctx, $state );
        return $matched[0];
    }

    method coerce_options ( $user_opts = {}, $abi = undef, $host_abi = undef ) {
        die "coerce_options() expects a HASH ref\n" unless ref($user_opts) eq 'HASH';
        my ( %coerced, %explicit );
        my $tmp_ctx;
        for my ( $k, $meta )( $options_spec->%* ) {
            next unless exists $meta->{default};
            my $t = $meta->{type};
            my $d = $meta->{default};
            if ( ref($d) eq 'CODE' ) {
                $tmp_ctx //= Xeno::Recipe::Context->new( xenofile => $self, abi => $abi // Xeno::ABI->host_abi,
                    host_abi => $host_abi // Xeno::ABI->host_abi );
                $d = $d->($tmp_ctx);
            }
            $coerced{$k} = !defined($d) ? undef : $t eq 'bool' ? coerce_bool( $d, $k ) : $t eq 'tristate' ? coerce_tristate( $d, $k ) : $d;
        }
        for my ( $k, $v )( $user_opts->%* ) {
            if ( !exists $options_spec->{$k} ) {
                if ( $k eq 'build_type' || $k eq 'mode' ) {
                    $coerced{$k}  = "$v";
                    $explicit{$k} = true;
                    next;
                }
                if ( $k eq 'shared' ) {
                    $coerced{$k}  = coerce_bool( $v, $k );
                    $explicit{$k} = true;
                    next;
                }
                if ( my $bt = $BUILTIN_OPT_TYPES{$k} ) {
                    $coerced{$k}  = $bt eq 'bool' ? coerce_bool( $v, $k ) : "$v";
                    $explicit{$k} = true;
                    next;
                }
                die "Unknown option '$k' for xenofile '$name'\n";
            }
            my $meta = $options_spec->{$k};
            my $t    = $meta->{type};
            my $val;
            if ( $t eq 'bool' ) {
                $val = coerce_bool( $v, $k );
            }
            elsif ( $t eq 'tristate' ) {
                $val = coerce_tristate( $v, $k );
            }
            elsif ( $t eq 'enum' ) {
                my @allowed = ( $meta->{values} // [] )->@*;
                die "Invalid value '$v' for enum option '$k' (allowed: " . join( ', ', @allowed ) . ")\n" unless grep { "$_" eq "$v" } @allowed;
                $val = "$v";
            }
            else {
                $val = $v;
            }
            if ( $meta->{readonly} && exists $coerced{$k} && !Xeno::Util::values_equal( $coerced{$k}, $val ) ) {
                die "Option '$k' is readonly for xenofile '$name'\n";
            }
            $coerced{$k}  = $val;
            $explicit{$k} = true;
        }
        return ( \%coerced, \%explicit );
    }

    method _expand_source_entry ( $entry, $ver, $ctx, $alias = 'default', $state = undef ) {
        if ( ref($entry) eq 'CODE' ) {
            my $res = $entry->($ctx);
            return () unless defined $res;
            return
                ref($res) eq 'ARRAY' ?
                map { $self->_expand_source_entry( $_, $ver, $ctx, $alias, $state ) } @$res :
                $self->_expand_source_entry( $res, $ver, $ctx, $alias, $state );
        }
        if ( ref($entry) eq 'HASH' && exists $entry->{_raw} ) {
            return () if defined( $entry->{when} ) && !eval_when( $entry->{when}, $ctx );
            return $self->_expand_source_entry( $entry->{_raw}, $ver, $ctx, $alias, $state );
        }
        if ( !ref($entry) && defined($entry) && $entry =~ /\S/ ) {
            my @unfiltered = $self->urls_for( $alias, undef, $state );
            my @templates  = $self->urls_for( $alias, $ctx,  $state );
            if ( !@unfiltered && $alias eq 'github' && defined($github) && $github ne '' ) {
                @unfiltered = @templates = ("https://github.com/$github.git");
            }
            if ( !@unfiltered && $alias eq 'default' ) {
                @unfiltered = $self->urls_for( 'archive', undef, $state );
                @templates  = $self->urls_for( 'archive', $ctx,  $state );
                if ( !@unfiltered ) {
                    @unfiltered = $self->urls( undef, $state );
                    @templates  = $self->urls( $ctx,  $state );
                    my @non_git_u = grep { my $u = ref($_) eq 'HASH' ? $_->{url} : $_; ref($u) || !looks_like_git_url($u) } @unfiltered;
                    my @non_git_t = grep { my $u = ref($_) eq 'HASH' ? $_->{url} : $_; ref($u) || !looks_like_git_url($u) } @templates;
                    @unfiltered = @non_git_u if @non_git_u;
                    @templates  = @non_git_t if @non_git_t;
                }
            }
            die "Version '$ver' (alias '$alias') in xenofile '$name' has no matching urls(...)\n" unless @unfiltered;
            return ()                                                                             unless @templates;
            my @expanded;
            for my $tpl (@templates) {
                my ( $u, $vfn, $ex, $sc )
                    = ref($tpl) eq 'HASH' ? ( $tpl->{url}, $tpl->{version_fn}, $tpl->{excludes}, $tpl->{strip_components} ) :
                    ( $tpl, undef, undef, undef );
                my $eff_ver = defined($vfn) ? $vfn->( $ver, $ctx ) : $ver;
                my @urls;
                if ( ref($u) eq 'CODE' ) {
                    my $res = $u->( $eff_ver, $ctx );
                    @urls = ( ref($res) eq 'ARRAY' ? @$res : ($res) ) if defined $res;
                }
                elsif ( defined $u ) {
                    @urls = ( $u =~ s/\$\((?:version|ver)\)/$eff_ver/gr );
                }
                for my $eu (@urls) {
                    push @expanded, { url => $eu, sha256 => $entry, strip_components => $sc // 1, ( defined $ex ? ( excludes => $ex ) : () ) };
                }
            }
            return () unless @expanded;
            if ( $alias eq 'github' || $alias eq 'git' || looks_like_git_url( $expanded[0]{url} ) ) {
                return { git_url => $expanded[0]{url}, ref => $entry };
            }
            my @non_git_exp = grep { !looks_like_git_url( $_->{url} ) } @expanded;
            @expanded = @non_git_exp if @non_git_exp;
            return @expanded;
        }
        return () unless ref($entry) eq 'HASH' && keys %$entry;
        return () if defined( $entry->{when} ) && !eval_when( $entry->{when}, $ctx );
        my $out = {%$entry};
        delete $out->{when};
        my $vfn     = delete $out->{version_fn};
        my $eff_ver = defined($vfn) ? $vfn->( $ver, $ctx ) : $ver;
        if ( ref( $out->{url} ) eq 'CODE' ) {
            $out->{url} = $out->{url}->( $eff_ver, $ctx );
        }
        elsif ( defined $out->{url} ) {
            $out->{url} =~ s/\$\((?:version|ver)\)/$eff_ver/g;
        }
        if ( defined $github && $github ne '' ) {
            if ( defined $out->{github_release} ) {
                my $tag   = ( $out->{release_tag} // $out->{tag} // $eff_ver ) =~ s/\$\((?:version|ver)\)/$eff_ver/gr;
                my $asset = delete $out->{github_release};
                $asset =~ s/\$\((?:version|ver)\)/$eff_ver/g;
                $out->{url} //= "https://github.com/$github/releases/download/$tag/$asset";
            }
            elsif ( defined $out->{github_archive} ) {
                my $tag = ( delete $out->{github_archive} ) =~ s/\$\((?:version|ver)\)/$eff_ver/gr;
                $out->{url} //= "https://github.com/$github/archive/refs/tags/$tag.tar.gz";
            }
            elsif ( defined $out->{release} && !defined $out->{url} ) {
                my $tag   = ( $out->{tag} // "v$eff_ver" ) =~ s/\$\((?:version|ver)\)/$eff_ver/gr;
                my $asset = $out->{release};
                $asset =~ s/\$\((?:version|ver)\)/$eff_ver/g;
                $out->{url} = "https://github.com/$github/releases/download/$tag/$asset";
            }
        }
        $out->{git_url} //= $git_url
            if !defined $out->{url} &&
            defined $git_url &&
            ( defined $out->{tag} || defined $out->{ref} || defined $out->{commit} || defined $out->{branch} );
        return $out;
    }

    method resolve_sources ( $ver, $ctx, $state = undef ) {
        $state //= $self->_effective_source_state($ctx);
        my $eff_sd = $state->{sourcedir};
        if ( defined $eff_sd && $eff_sd ne '' ) {
            my $base_dir = defined($file_path)                                                   ? dirname($file_path)                      : undef;
            my $abs_sd   = ( defined($base_dir) && !File::Spec->file_name_is_absolute($eff_sd) ) ? File::Spec->catdir( $base_dir, $eff_sd ) : $eff_sd;
            return [ { local_dir => File::Spec->canonpath($abs_sd) } ];
        }
        if ( defined $ver && $ver =~ /\A#(.+)\z/ ) {
            my $ref  = $1;
            my $gurl = $git_url // die "Recipe '$name' has no git_url for ref '#$ref'\n";
            return [ { git_url => $gurl, ref => $ref } ];
        }
        my $vspec  = $state->{versions};
        my $bucket = $vspec->{$ver};
        return [] unless defined $bucket;
        if ( ref($bucket) eq 'HASH' && exists $bucket->{entries} && exists $bucket->{order} ) {
            my @out;
            for my $al ( $bucket->{order}->@* ) {
                my $raw  = $bucket->{entries}{$al};
                my @list = ref($raw) eq 'ARRAY' ? map { ref($_) eq 'ARRAY' ? @$_ : $_ } @$raw : ($raw);
                push @out, map { $self->_expand_source_entry( $_, $ver, $ctx, $al, $state ) } @list;
            }
            return \@out;
        }
        my @list = ref($bucket) eq 'ARRAY' ? @$bucket : ($bucket);
        return [ map { $self->_expand_source_entry( $_, $ver, $ctx, 'default', $state ) } @list ];
    }

    method resolve_extsources ( $target_abi = undef, %opts ) {
        my $abi      = $target_abi     // Xeno::ABI->host_abi;
        my $host_abi = $opts{host_abi} // Xeno::ABI->host_abi;
        my ( $coerced, $explicit ) = $self->coerce_options( $opts{options} // {}, $abi, $host_abi );
        my $ctx
            = Xeno::Recipe::Context->new( xenofile => $self, abi => $abi, host_abi => $host_abi, options => $coerced, explicit_options => $explicit );
        my @out;
        for my $entry ( $extsources_spec->@* ) {
            next unless eval_when( $entry->{when}, $ctx );
            push @out, $entry->{spec};
        }
        return @out;
    }

    method resolve_patches ( $ver, $ctx ) {
        my @out;
        my $base_dir = defined($file_path) ? dirname($file_path) : undef;
        for my $pe ( $patches_spec->@* ) {
            if ( defined $pe->{constraint} ) {
                next unless $ver !~ /\A#/ && $pe->{constraint}->satisfies($ver);
            }
            next unless eval_when( $pe->{spec}{when}, $ctx );
            my %ps = $pe->{spec}->%*;
            delete $ps{when};
            if ( defined $ps{path} ) {
                my $path = $ps{path};
                if ( defined $base_dir && !File::Spec->file_name_is_absolute($path) ) {
                    my $rel_xenofile = File::Spec->catfile( $base_dir, $path );
                    my $has_rel      = ( $rel_xenofile =~ /[*?\[]/ ) ? scalar( bsd_glob($rel_xenofile) ) : -e $rel_xenofile;
                    my $has_cwd      = ( $path         =~ /[*?\[]/ ) ? scalar( bsd_glob($path) )         : -e $path;
                    $path = $rel_xenofile if $has_rel || !$has_cwd;
                }
                $path = File::Spec->canonpath($path);
                if ( $path =~ /[*?\[]/ ) {
                    my @matches = sort grep { -e $_ } map { File::Spec->canonpath($_) } bsd_glob($path);
                    for my $match (@matches) {
                        my %copy = %ps;
                        $copy{path} = $match;
                        _finalize_patch_meta( \%copy, $name );
                        push @out, \%copy;
                    }
                    next;
                }
                $ps{path} = $path;
            }
            _finalize_patch_meta( \%ps, $name );
            push @out, \%ps;
        }
        return \@out;
    }

    method _eval_meta_list ( $spec_list, $ctx ) {
        my @out;
        for my $entry (@$spec_list) {
            next unless eval_when( $entry->{when}, $ctx );
            for my $item ( $entry->{items}->@* ) {
                if ( ref($item) eq 'CODE' ) {
                    for my $r ( $item->($ctx) ) {
                        push @out, ( ref($r) eq 'ARRAY' ? $r->@* : ( defined($r) ? ($r) : () ) );
                    }
                }
                elsif ( ref($item) eq 'ARRAY' ) {
                    push @out, $item->@*;
                }
                elsif ( defined $item ) {
                    push @out, $item;
                }
            }
        }
        return \@out;
    }

    method evaluate ( $target_abi, %opts ) {
        my $abi      = $target_abi     // Xeno::ABI->host_abi;
        my $host_abi = $opts{host_abi} // Xeno::ABI->host_abi;
        my ( $coerced, $explicit ) = $self->coerce_options( $opts{options} // {}, $abi, $host_abi );
        my $probe_ctx
            = Xeno::Recipe::Context->new( xenofile => $self, abi => $abi, host_abi => $host_abi, options => $coerced, explicit_options => $explicit );
        my $state = $self->_effective_source_state($probe_ctx);
        my $ver   = $opts{version} // $self->select_version( $opts{constraint}, $probe_ctx, $state );
        $ver //= '0.0.0' if !defined($ver) && !$state->{version_order}->@*;
        die "No matching version found in xenofile '$name'\n" unless defined $ver;
        my $ctx = Xeno::Recipe::Context->new(
            xenofile         => $self,
            abi              => $abi,
            host_abi         => $host_abi,
            version          => $ver,
            options          => $coerced,
            explicit_options => $explicit
        );
        $_->($ctx) for $on_load_hooks->@*;
        my $eval_components = $self->components_spec;

        if ( $on_component_hooks->%* ) {
            for my $cname ( sort keys $on_component_hooks->%* ) {
                my $comp = $eval_components->{$cname} //= {
                    name         => $cname,
                    links        => [],
                    defines      => [],
                    include_dirs => [],
                    lib_dirs     => [],
                    frameworks   => [],
                    requires     => [],
                    desc         => undef
                };
                $on_component_hooks->{$cname}->( $ctx, $comp );
            }
        }
        my $sources = $self->resolve_sources( $ver, $ctx, $state );
        $ctx->set_source( $sources->[0] ) if $sources->@*;
        for my $pr ( $prereqs_spec->@* ) {
            next unless eval_when( $pr->{when}, $ctx );
            my $t = $pr->{type};
            if    ( $t eq 'requires' )      { $ctx->add_requires( $pr->{spec}, ( $pr->{private} ? ( private => true ) : () ) ) }
            elsif ( $t eq 'requires_tool' ) { $ctx->add_requires_tool( $pr->{spec} ) }
            elsif ( $t eq 'recommends' )    { $ctx->add_recommends( $pr->{spec}, ( $pr->{private} ? ( private => true ) : () ) ) }
            elsif ( $t eq 'conflicts' )     { $ctx->add_conflicts( $pr->{spec} ) }
        }
        my $patches  = $self->resolve_patches( $ver, $ctx );
        my $eff_hash = $xeno_hash // '';
        if ( $patches->@* ) {
            my @ids = map {
                join( ':',
                    defined $_->{sha256} ? $_->{sha256} : defined $_->{url} ? "url:$_->{url}" : defined $_->{path} ? "path:$_->{path}" : '',
                    ( $_->{reverse} ? 'reverse' : 'forward' ),
                    ( $_->{strip}  // 1 ),
                    ( $_->{subdir} // '' ) )
            } $patches->@*;
            $eff_hash = sha256_hex( join( "\n", $eff_hash, @ids ) );
        }
        my $eff_driver   = ( $sources->@* && ref( $sources->[0] ) eq 'HASH' && defined $sources->[0]{driver} ) ? $sources->[0]{driver} : $driver;
        my $cmake_args   = $self->_eval_meta_list( $cmake_args_spec,   $ctx );
        my $syslinks     = $self->_eval_meta_list( $syslinks_spec,     $ctx );
        my $frameworks   = $self->_eval_meta_list( $frameworks_spec,   $ctx );
        my $top_cflags   = $self->_eval_meta_list( $top_cflags_spec,   $ctx );
        my $top_cxxflags = $self->_eval_meta_list( $top_cxxflags_spec, $ctx );
        my $top_defines  = $self->_eval_meta_list( $top_defines_spec,  $ctx );
        my $top_ldflags  = $self->_eval_meta_list( $top_ldflags_spec,  $ctx );
        my $top_incdirs  = $self->_eval_meta_list( $top_incdirs_spec,  $ctx );
        my $top_links    = $self->_eval_meta_list( $top_links_spec,    $ctx );
        my @lg_raw;

        for my $entry ( $linkgroups_spec->@* ) {
            next unless eval_when( $entry->{when}, $ctx );
            push @lg_raw, $entry->{items}->@*;
        }
        my @all_libs     = ( @$top_links, $ctx->libs, @$syslinks, $ctx->syslinks );
        my @all_fw       = ( $ctx->frameworks, @$frameworks );
        my $eff_drv_args = @$cmake_args ? [ ( ref($driver_args) eq 'ARRAY' ? @$driver_args : () ), @$cmake_args ] : $driver_args;
        my @exts         = map { $_->{spec} } grep { eval_when( $_->{when}, $ctx ) } $extsources_spec->@*;
        my %merged_pol   = ( $policies_spec->%*, $ctx->policies->%* );
        return {
            xenofile           => $self,
            context            => $ctx,
            version            => $ver,
            authors            => [ $self->authors ],
            xeno_hash          => $eff_hash,
            driver             => $eff_driver,
            driver_args        => $eff_drv_args,
            sources            => $sources,
            patches            => $patches,
            extsources         => \@exts,
            options            => $ctx->options,
            explicit_options   => $ctx->explicit_options,
            requires           => [ $ctx->requires ],
            requires_tool      => [ $ctx->requires_tool ],
            recommends         => [ $ctx->recommends ],
            conflicts          => [ $ctx->conflicts ],
            private_deps       => $ctx->private_deps,
            policies           => \%merged_pol,
            cflags             => [ @$top_cflags,   $ctx->cflags ],
            cxxflags           => [ @$top_cxxflags, $ctx->cxxflags ],
            defines            => [ @$top_defines,  $ctx->defines ],
            ldflags            => [ @$top_ldflags,  $ctx->ldflags ],
            include_dirs       => [ @$top_incdirs,  $ctx->include_dirs ],
            frameworks         => \@all_fw,
            libs               => \@all_libs,
            explicit_libs      => [ @$top_links, $ctx->libs ],
            syslinks           => [ @$syslinks,  $ctx->syslinks ],
            link_groups        => [ @lg_raw,     $ctx->link_groups ],
            env                => $ctx->receipt_env,
            pathenvs           => $ctx->pathenvs,
            components         => $eval_components,
            default_components => [ $self->default_components ]
        };
    }
};
#
1;
