use v5.40;
use experimental qw[class builtin];
#
class Xeno::Build v0.0.3 {
    use Config qw[%Config];
    use Digest::SHA;
    use File::Basename qw[basename dirname];
    use File::Find;
    use File::Spec;
    use Xeno::ABI;
    use Xeno::Build::Context;
    use Xeno::Fetch;
    use Xeno::Patch;
    use Xeno::Receipt;
    use Xeno::Store;
    use Xeno::Tool::Autotools;
    use Xeno::Tool::Cargo;
    use Xeno::Tool::Cmake;
    use Xeno::Tool::Make;
    use Xeno::Tool::Meson;
    use Xeno::Tool::Msbuild;
    use Xeno::Tool::Ninja;
    use Xeno::Tool::Xmake;
    use Xeno::Tool::Zig;
    use Xeno::Util qw[:file detect_jobs find_in_env_path];
    #
    field $store              : param : reader = undef;
    field $fetcher            : param : reader = undef;
    field $jobs               : param : reader = undef;
    field $cmd_runner         : param = undef;
    field $provider_installer : param = undef;
    #
    ADJUST {
        $store   //= Xeno::Store->new;
        $fetcher //= Xeno::Fetch->new;
        $jobs    //= detect_jobs();
        die "Build 'store' must be a Xeno::Store\n"   unless $store isa Xeno::Store;
        die "Build 'fetcher' must be a Xeno::Fetch\n" unless $fetcher isa Xeno::Fetch;
    }
    my sub _is_macho_file ($path) {
        open my $fh, '<:raw', $path or return 0;
        my $buf = '';
        my $n   = read( $fh, $buf, 4 );
        close $fh;
        return 0 unless defined($n) && $n == 4;
        my $magic = unpack( 'N', $buf );
        return 1 if $magic == 0xfeedface;    # MH_MAGIC
        return 1 if $magic == 0xcefaedfe;    # MH_CIGAM
        return 1 if $magic == 0xfeedfacf;    # MH_MAGIC_64
        return 1 if $magic == 0xcffaedfe;    # MH_CIGAM_64
        return 1 if $magic == 0xcafebabe;    # FAT_MAGIC
        return 1 if $magic == 0xbebafeca;    # FAT_CIGAM (as big-endian uint32)
        return 1 if $magic == 0xcafebabf;    # FAT_MAGIC_64
        return 1 if $magic == 0xbfbafeca;    # FAT_CIGAM_64
        return 0;
    }

    method build_environment ( $abi, $dep_receipts, $tool_receipts ) {
        my %env      = %ENV;
        my $host_os  = $^O;
        my $host_sep = Xeno::Util::is_windows_os($host_os) ? ';' : $Config{path_sep};

        # Provide a lightweight 'rm' shim on native Windows for Unix-style Makefiles
        if ( Xeno::Util::is_windows_os($^O) ) {
            state $rm_shim_dir;
            unless ( defined $rm_shim_dir && -d $rm_shim_dir ) {
                require File::Temp;
                $rm_shim_dir = File::Temp::tempdir( CLEANUP => 1 );
                my $rm_bat = File::Spec->catfile( $rm_shim_dir, 'rm.bat' );
                open my $fh, '>', $rm_bat or die "Cannot create Windows rm shim: $!\n";
                print $fh <<~'BAT';
                    @echo off
                    setlocal enabledelayedexpansion
                    :loop
                    if "%~1"=="" goto done
                    if "%~1"=="-f" (shift & goto loop)
                    if "%~1"=="-rf" (shift & goto loop)
                    if "%~1"=="-fr" (shift & goto loop)
                    if "%~1"=="-r"  (shift & goto loop)
                    del /F /Q "%~1" 2>nul
                    shift
                    goto loop
                    :done
                    BAT
                close $fh;
            }
            my @cur = defined( $env{PATH} ) && $env{PATH} ne '' ? split( /;/, $env{PATH} ) : ();
            $env{PATH} = join( ';', Xeno::Util::dedup_first( $rm_shim_dir, @cur ) );
        }
        for my $dep ( reverse @$dep_receipts ) {
            my $merged = $dep->build_env( \%env, os => $host_os, path_sep => $host_sep );
            %env = %$merged;
        }
        for my $tool ( reverse @$tool_receipts ) {
            my $merged = $tool->build_env( \%env, os => $host_os, path_sep => $host_sep );
            %env = %$merged;
        }
        my @tool_bins = map { $_->bin_dirs } @$tool_receipts;
        if (@tool_bins) {
            my @cur = defined( $env{PATH} ) && $env{PATH} ne '' ? split( /\Q$host_sep\E/, $env{PATH} ) : ();
            $env{PATH} = join( $host_sep, Xeno::Util::dedup_first( @tool_bins, @cur ) );
        }
        my @pc_dirs    = Xeno::Util::dedup_first( map { $_->pkgconfig_dirs } @$dep_receipts );
        my @cmake_dirs = Xeno::Util::dedup_first( ( map { $_->cmake_prefix_dirs } @$dep_receipts ), ( map { $_->prefix // () } @$dep_receipts ) );
        if (@pc_dirs) {
            my @cur = defined( $env{PKG_CONFIG_PATH} ) && $env{PKG_CONFIG_PATH} ne '' ? split( /\Q$host_sep\E/, $env{PKG_CONFIG_PATH} ) : ();
            $env{PKG_CONFIG_PATH} = join( $host_sep, Xeno::Util::dedup_first( @pc_dirs, @cur ) );
        }
        if (@cmake_dirs) {
            my @cur = defined( $env{CMAKE_PREFIX_PATH} ) && $env{CMAKE_PREFIX_PATH} ne '' ? split( /\Q$host_sep\E/, $env{CMAKE_PREFIX_PATH} ) : ();
            $env{CMAKE_PREFIX_PATH} = join( $host_sep, Xeno::Util::dedup_first( @cmake_dirs, @cur ) );
        }
        return \%env;
    }

    method unnest_destdir ($stage_dir) {
        my $has_top = -d "$stage_dir/include" || -d "$stage_dir/lib" || -d "$stage_dir/lib64" || -d "$stage_dir/bin";
        return if $has_top;
        for my $nested ( File::Spec->catdir( $stage_dir, 'usr', 'local' ), File::Spec->catdir( $stage_dir, 'usr' ) ) {
            next unless -d $nested;
            if ( -d "$nested/include" || -d "$nested/lib" || -d "$nested/lib64" || -d "$nested/bin" || -d "$nested/share" ) {
                merge_move_tree $nested, $stage_dir;
                rmdir $nested;
                rmdir File::Spec->catdir( $stage_dir, 'usr' );
            }
        }
    }

    method fixup_apple_rpaths ( $ctx, $shared_libs ) {
        return unless $ctx->is_apple && @$shared_libs;
        my $tool = find_in_env_path( 'install_name_tool', $ctx->env, $ctx->host_abi ) // return;
        for my $dylib (@$shared_libs) {
            next unless -f $dylib && !-l $dylib;
            next unless _is_macho_file($dylib);    # skip non-Mach-O placeholders/stubs
            my $base = basename($dylib);
            $ctx->run( $tool, '-id', "\@rpath/$base", $dylib );
        }
    }

    method scan_stage ( $stage_dir, $abi, $kind = 'library' ) {
        my ( @bin_dirs,       @inc_dirs,       @lib_dirs, @pc_dirs,   @cmake_dirs );
        my ( @shared_runtime, @shared_implibs, @static,   @lib_stems, @dll_stems );
        my $bin = File::Spec->catdir( $stage_dir, 'bin' );
        push @bin_dirs, $bin if -d $bin;
        my $inc = File::Spec->catdir( $stage_dir, 'include' );
        push @inc_dirs, $inc if -d $inc;
        for my $lname (qw[lib lib64]) {
            my $ld = File::Spec->catdir( $stage_dir, $lname );
            next unless -d $ld;
            push @lib_dirs, $ld;
            my $pc = File::Spec->catdir( $ld, 'pkgconfig' );
            push @pc_dirs, $pc if -d $pc;
            my $cm = File::Spec->catdir( $ld, 'cmake' );
            push @cmake_dirs, $cm if -d $cm;
        }
        my $spc = File::Spec->catdir( $stage_dir, 'share', 'pkgconfig' );
        push @pc_dirs, $spc if -d $spc;
        my $scm = File::Spec->catdir( $stage_dir, 'share', 'cmake' );
        push @cmake_dirs, $scm if -d $scm;
        for my $pair ( ( map { [ $_, true ] } @lib_dirs ), ( map { [ $_, false ] } @bin_dirs ) ) {
            my ( $dir, $in_lib_dir ) = @$pair;
            opendir( my $dh, $dir ) or next;
            my @files = sort readdir($dh);
            closedir($dh);
            for my $f (@files) {
                my $full = File::Spec->catfile( $dir, $f );
                next unless -f $full;
                if ( $abi->is_windows ) {
                    if ( $f =~ /\.dll\z/i ) {
                        push @shared_runtime, $full;
                        push @dll_stems,      $1 if $in_lib_dir && $f =~ /\A(?:lib)?(.+?)\.dll\z/i;
                    }
                    elsif ( $f =~ /\Alib(.+?)\.dll\.a\z/i ) {
                        push @shared_implibs, $full;
                        push @lib_stems,      $1;
                    }
                    elsif ( $f =~ /\Alib(.+?)\.a\z/i ) {
                        push @static,    $full;
                        push @lib_stems, $1;
                    }
                    elsif ( $f =~ /\A(.+?)\.lib\z/i ) {
                        my $stem   = $1;
                        my $is_imp = false;
                        if ( open my $lfh, '<:raw', $full ) {
                            read( $lfh, my $hdr, 4096 );
                            close $lfh;
                            if ( defined($hdr) && $hdr =~ /\A!<arch>\n/ ) {
                                $is_imp = ( index( $hdr, '__IMPORT_DESCRIPTOR_' ) >= 0 ) ? true : false;
                            }
                            elsif ( $abi->is_shared && @shared_runtime ) {
                                $is_imp = true;
                            }
                        }
                        push @{ $is_imp ? \@shared_implibs : \@static }, $full;
                        push @lib_stems,                                 $stem;
                    }
                }
                elsif ( $abi->os eq 'cygwin' || $abi->os eq 'msys' ) {
                    if ( $f =~ /\.dll\z/i ) {
                        push @shared_runtime, $full;
                        push @dll_stems,      $1 if $in_lib_dir && $f =~ /\A(?:lib|cyg)?(.+?)\.dll\z/i;
                    }
                    elsif ( $f =~ /\Alib(.+?)\.dll\.a\z/i ) {
                        push @shared_implibs, $full;
                        push @lib_stems,      $1;
                    }
                    elsif ( $f =~ /\Alib(.+?)\.so(?:\.\d+)*\z/ ) {
                        push @shared_runtime, $full;
                        push @lib_stems,      $1;
                    }
                    elsif ( $f =~ /\Alib(.+?)\.a\z/i ) {
                        push @static,    $full;
                        push @lib_stems, $1;
                    }
                }
                elsif ( $abi->is_apple ) {
                    if ( $f =~ /\Alib(.+?)\.dylib\z/ ) {
                        push @shared_runtime, $full;
                        push @lib_stems,      $1;
                    }
                    elsif ( $f =~ /\Alib(.+?)\.a\z/ ) {
                        push @static,    $full;
                        push @lib_stems, $1;
                    }
                }
                else {
                    if ( $f =~ /\Alib(.+?)\.so(?:\.\d+)*\z/ ) {
                        push @shared_runtime, $full;
                        push @lib_stems,      $1;
                    }
                    elsif ( $f =~ /\Alib(.+?)\.a\z/ ) {
                        push @static,    $full;
                        push @lib_stems, $1;
                    }
                }
            }
        }
        if ( $abi->is_apple && @lib_stems ) {
            my %exact = map { $_ => true } @lib_stems;
            @lib_stems = grep {
                my $s        = $_;
                my $is_alias = false;
                while ( $s =~ s/\.\d+\z// ) {
                    if ( $exact{$s} ) {
                        $is_alias = true;
                        last;
                    }
                }
                !$is_alias;
            } @lib_stems;
        }
        my @shared = @shared_runtime ? @shared_runtime : @shared_implibs;
        @lib_stems = @dll_stems if !@lib_stems && @dll_stems;
        @lib_stems = ()         if $kind eq 'binary' || $kind eq 'toolchain' || $kind eq 'header_only';
        return {
            bin_dirs          => [ Xeno::Util::dedup_first(@bin_dirs) ],
            include_dirs      => [ Xeno::Util::dedup_first(@inc_dirs) ],
            lib_dirs          => [ Xeno::Util::dedup_first(@lib_dirs) ],
            pkgconfig_dirs    => [ Xeno::Util::dedup_first(@pc_dirs) ],
            cmake_prefix_dirs => [ Xeno::Util::dedup_first(@cmake_dirs) ],
            shared_libs       => [ Xeno::Util::dedup_first(@shared) ],
            static_libs       => [ Xeno::Util::dedup_last(@static) ],
            libs              => [ Xeno::Util::dedup_last(@lib_stems) ]
        };
    }

    method run_driver ( $driver_name, $ctx, $driver_args = undef, %opts ) {
        my $d        = lc( $driver_name // 'custom' );
        my $src_meta = ref( $ctx->source ) eq 'HASH' ? $ctx->source : {};
        my $subdir   = $opts{subdir};
        my $src_root = defined $subdir ? File::Spec->catdir( $ctx->src_dir, $subdir ) : $ctx->src_dir;
        if ( $d eq 'archive' || $d eq 'binary' ) {
            if ( ref($driver_args) eq 'HASH' && ref( $driver_args->{files} ) eq 'HASH' ) {
                for my ( $rel_src, $rel_dst )( $driver_args->{files}->%* ) {
                    my $s = File::Spec->catfile( $src_root,       $rel_src );
                    my $t = File::Spec->catfile( $ctx->stage_dir, $rel_dst );
                    Xeno::Util::ensure_parent_dir($t);
                    copy( $s, $t ) or die "archive driver failed copying '$s' to '$t': $!\n";
                }
            }
            else {
                copy_tree( $src_root, $ctx->stage_dir );
            }
            return true;
        }
        if ( $d eq 'header_only' ) {
            my $inc_sub
                = ( ref($driver_args) eq 'HASH' && defined $driver_args->{include_dir} ) ? $driver_args->{include_dir} :
                defined $src_meta->{include_subdir}                                      ? $src_meta->{include_subdir} :
                'include';
            my $cand    = File::Spec->catdir( $src_root, $inc_sub );
            my $src_inc = -d $cand ? $cand : $src_root;
            copy_tree $src_inc, File::Spec->catdir( $ctx->stage_dir, 'include' );
            return true;
        }
        return Xeno::Tool::Autotools->new->run_all( $ctx, $driver_args, %opts ) if $d eq 'autotools';
        return Xeno::Tool::Cargo->new->run_all( $ctx, $driver_args, %opts )     if $d eq 'cargo';
        return Xeno::Tool::Cmake->new->run_all( $ctx, $driver_args, %opts )     if $d eq 'cmake';
        return Xeno::Tool::Make->new->run_all( $ctx, $driver_args, %opts )      if $d eq 'make';
        return Xeno::Tool::Meson->new->run_all( $ctx, $driver_args, %opts )     if $d eq 'meson';
        return Xeno::Tool::Msbuild->new->run_all( $ctx, $driver_args, %opts )   if $d eq 'msbuild';
        return Xeno::Tool::Ninja->new->run_all( $ctx, $driver_args, %opts )     if $d eq 'ninja';
        return Xeno::Tool::Xmake->new->run_all( $ctx, $driver_args, %opts )     if $d eq 'xmake';
        return Xeno::Tool::Zig->new->run_all( $ctx, $driver_args, %opts )       if $d eq 'zig';
        #
        die "Unknown build driver '$driver_name'\n";
    }

    method _apply_source_subdir ( $src, $src_dir ) {
        return unless ref($src) eq 'HASH' && defined $src->{subdir} && $src->{subdir} ne '';
        my $sub = File::Spec->catdir( $src_dir, grep { $_ ne '' } split m{[/\\]+}, $src->{subdir} );
        return unless -d $sub;
        merge_move_tree( $sub, $src_dir );
        remove_tree($sub) if -d $sub;
        return;
    }

    method detect_driver ( $src_dir, $ctx = undef ) {
        return undef unless defined $src_dir && -d $src_dir;
        return 'cmake' if -f File::Spec->catfile( $src_dir, 'CMakeLists.txt' );
        return 'meson' if -f File::Spec->catfile( $src_dir, 'meson.build' );
        return 'cargo' if -f File::Spec->catfile( $src_dir, 'Cargo.toml' );
        return 'zig'   if -f File::Spec->catfile( $src_dir, 'build.zig' );
        return 'xmake' if -f File::Spec->catfile( $src_dir, 'xmake.lua' );
        return 'ninja' if -f File::Spec->catfile( $src_dir, 'build.ninja' );
        my $is_windows = $ctx ? $ctx->is_windows : Xeno::Util::is_windows_os($^O);
        return 'autotools' if -f File::Spec->catfile( $src_dir, 'configure' ) && !$is_windows;

        if ( -f File::Spec->catfile( $src_dir, 'Makefile' ) ||
            -f File::Spec->catfile( $src_dir, 'makefile' ) ||
            -f File::Spec->catfile( $src_dir, 'GNUmakefile' ) ) {
            return 'make';
        }
        return undef;
    }

    method _acquire_sources ( $sources, $src_dir ) {
        return unless defined $sources && @$sources;
        my $last_err;
        for my $src (@$sources) {
            my $commit;
            my $ok = eval {
                if ( defined $src->{local_dir} ) {
                    die "Local source directory '$src->{local_dir}' does not exist\n" unless -d $src->{local_dir};
                    copy_tree( $src->{local_dir}, $src_dir );
                    $commit = undef;
                }
                elsif ( defined $src->{git_url} ) {
                    $commit = $fetcher->checkout_git(
                        $src->{git_url}, $src_dir,
                        ref        => $src->{ref}        // $src->{tag} // $src->{commit} // $src->{branch},
                        depth      => $src->{depth}      // 1,
                        submodules => $src->{submodules} // true
                    );
                }
                elsif ( defined $src->{url} ) {
                    $fetcher->fetch_and_extract(
                        $src->{url}, $src_dir,
                        sha256           => $src->{sha256},
                        filename         => $src->{filename},
                        strip_components => $src->{strip_components} // 1,
                        format           => $src->{format},
                        excludes         => $src->{excludes}
                    );
                    $commit = undef;
                }
                else {
                    die "Source entry missing both 'url' and 'git_url'\n";
                }
                $self->_apply_source_subdir( $src, $src_dir );
                1;
            };
            return ( $commit, $src ) if $ok;
            $last_err = $@;
        }
        die $last_err if defined $last_err;
        return;
    }
    my sub _looks_like_patch_archive ($name) {
        return false unless defined $name && $name ne '';
        my $lc = lc($name);
        return $lc =~ /\.(?:tar\.gz|tgz|tar\.bz2|tbz2?|tar\.xz|txz|tar\.zst|tzst|tar|zip|7z)\z/ ? true : false;
    }
    my sub _patch_files_in_dir ($dir) {
        my @files;
        File::Find::find(
            {   no_chdir => 1,
                wanted   => sub { push @files, $File::Find::name if -f $File::Find::name }
            },
            $dir
        );
        @files = sort @files;
        my @preferred = grep { $_ =~ /\.(?:patch|diff)(?:\.(?:gz|xz|bz2|zst))?\z/i } @files;
        return @preferred ? @preferred : @files;
    }

    method _apply_patch_item ( $patch_file, $target_dir, %opts ) {
        my $strip   = $opts{strip} // 1;
        my $reverse = $opts{reverse} ? true : false;
        my $name    = $opts{name} // basename($patch_file);
        my $is_dir  = -d $patch_file;
        my $archive = ( $opts{archive} || ( !$is_dir && _looks_like_patch_archive($name) ) ) ? true : false;
        if ($archive) {
            my $work_dir = $opts{work_dir} // dirname($target_dir);
            my $tmp      = File::Spec->catdir( $work_dir, '.xeno-patch-' . substr( Digest::SHA::sha256_hex( $name . "\0" . $patch_file ), 0, 16 ) );
            File::Path::remove_tree($tmp) if -d $tmp;
            Xeno::Util::ensure_dir($tmp);
            $fetcher->extract( $patch_file, $tmp, strip_components => 0 );
            return $self->_apply_patch_item(
                $tmp, $target_dir,
                strip    => $strip,
                reverse  => $reverse,
                name     => $name,
                work_dir => $work_dir,
                archive  => false
            );
        }
        if ($is_dir) {
            my @files = _patch_files_in_dir($patch_file);
            die "Patch directory '$patch_file' contains no patch files\n" unless @files;
            for my $f (@files) {
                $self->_apply_patch_item( $f, $target_dir, strip => $strip, reverse => $reverse, work_dir => $opts{work_dir} );
            }
            return;
        }
        Xeno::Patch->apply_file( $patch_file, $target_dir, strip => $strip, reverse => $reverse );
        return;
    }

    method build_node ( $node, %opts ) {
        my $on_event      = $opts{on_event};
        my $xenofile      = $node->{xenofile}    // die "build_node requires a xenofile on node '$node->{name}'\n";
        my $abi           = $node->{abi}         // Xeno::ABI->host_abi;
        my $host_abi      = $opts{host_abi}      // Xeno::ABI->host_abi;
        my $dep_receipts  = $opts{dep_receipts}  // [];
        my $tool_receipts = $opts{tool_receipts} // [];
        my $dep_digests   = $node->{dep_digests} // [ map { $_->digest } grep { defined $_->digest } @$dep_receipts ];
        my $eval          = $node->{evaluation}  // {};
        my $eff_xeno_hash = $node->{xeno_hash}   // $eval->{xeno_hash} // $xenofile->xeno_hash;
        my $xeno_dir      = defined( $xenofile->file_path ) ? dirname( $xenofile->file_path ) : undef;
        my $digest        = $node->{digest} // $store->compute_digest(
            name         => $xenofile->name,
            version      => $node->{version},
            kind         => $node->{kind} // $xenofile->kind,
            xeno_hash    => $eff_xeno_hash,
            abi          => $abi,
            options      => $node->{options} // {},
            dependencies => $dep_digests
        );
        my $slot = $store->slot_dir(
            name    => $xenofile->name,
            version => $node->{version},
            abi_key => $node->{abi_key} // $abi->abi_key( $node->{kind} // $xenofile->kind ),
            digest  => $digest
        );
        return $store->load_receipt($slot) if !$opts{force} && $store->has_slot($slot);
        my $work = $store->prepare_work($digest);
        my $env  = $self->build_environment( $abi, $dep_receipts, $tool_receipts );
        $env->{XENO_STAGE}  = $work->{stage};
        $env->{XENO_PREFIX} = $work->{stage};
        $env->{XENO_SRC}    = $work->{src};
        my ( $commit, $acquired_src );

        if ( defined $xenofile->download_hook ) {
            $on_event->( 'log', $node, 'running custom on_download...' ) if $on_event;
            my $dl_ctx = Xeno::Build::Context->new(
                abi         => $abi,
                host_abi    => $host_abi,
                name        => $xenofile->name,
                version     => $node->{version},
                kind        => $node->{kind} // $xenofile->kind,
                src_dir     => $work->{src},
                build_dir   => $work->{bld},
                stage_dir   => $work->{stage},
                xeno_dir    => $xeno_dir,
                options     => $node->{options} // {},
                deps        => $dep_receipts,
                tools       => $tool_receipts,
                env         => $env,
                jobs        => $jobs,
                cmd_runner  => $cmd_runner,
                builder     => $self,
                policies    => $node->{policies} // $eval->{policies} // {},
                receipt_env => $eval->{env} // {},
                pathenvs    => $node->{pathenvs} // $eval->{pathenvs} // {},
                source      => ( $node->{sources} // [] )->[0]
            );
            $xenofile->download_hook->($dl_ctx);
        }
        else {
            if ( ( $node->{sources} // [] )->@* ) {
                $on_event->( 'log', $node, 'fetching sources...' ) if $on_event;
            }
            ( $commit, $acquired_src ) = $self->_acquire_sources( $node->{sources} // [], $work->{src} );
        }
        my $patches = $node->{patches} // $eval->{patches} // [];
        if (@$patches) {
            $on_event->( 'log', $node, 'applying patches...' ) if $on_event;
            my $src_root = $work->{src};
            my $src_subdir
                = ( ref($acquired_src) eq 'HASH' && defined $acquired_src->{subdir} && $acquired_src->{subdir} ne '' ) ? $acquired_src->{subdir} :
                undef;
            for my $p (@$patches) {
                my $strip   = $p->{strip} // 1;
                my $reverse = $p->{reverse} ? true : false;
                my $target  = $src_root;
                my $psub    = $p->{subdir} // $src_subdir;
                if ( defined $psub && $psub ne '' ) {
                    my $cand = File::Spec->catdir( $src_root, grep { $_ ne '' } split m{[/\\]+}, $psub );
                    $target = $cand if -d $cand;
                }
                if ( defined $p->{content} ) {
                    Xeno::Patch->apply_text( $p->{content}, $target, strip => $strip, reverse => $reverse );
                }
                elsif ( defined $p->{path} ) {
                    my $pfile = $p->{path};
                    if ( defined $pfile && $pfile ne '' && !File::Spec->file_name_is_absolute($pfile) && !-e $pfile ) {
                        if ( defined $xeno_dir && $xeno_dir ne '' ) {
                            my $cand = File::Spec->catfile( $xeno_dir, $pfile );
                            $pfile = $cand if -e $cand;
                        }
                    }
                    $self->_apply_patch_item(
                        $pfile, $target,
                        strip    => $strip,
                        reverse  => $reverse,
                        work_dir => $work->{bld},
                        archive  => $p->{archive}
                    );
                }
                elsif ( defined $p->{url} ) {
                    my $name  = $p->{filename} // basename( $p->{url} );
                    my $pfile = $fetcher->download( $p->{url}, File::Spec->catfile( $work->{bld}, $name ), sha256 => $p->{sha256} );
                    $self->_apply_patch_item(
                        $pfile, $target,
                        strip    => $strip,
                        reverse  => $reverse,
                        work_dir => $work->{bld},
                        archive  => $p->{archive},
                        name     => $name
                    );
                }
                else {
                    die "Patch entry has no content/path/url\n";
                }
            }
        }
        my $first_src       = $acquired_src        // ( $node->{sources} // [] )->[0];
        my $eff_driver      = $eval->{driver}      // $xenofile->driver;
        my $eff_driver_args = $eval->{driver_args} // $xenofile->driver_args;
        if ( ref($first_src) eq 'HASH' ) {
            $eff_driver = $first_src->{driver} if defined $first_src->{driver} && $first_src->{driver} ne '';
            if ( ref( $first_src->{cmake_args} ) eq 'ARRAY' && $first_src->{cmake_args}->@* ) {
                $eff_driver_args = [ ( ref($eff_driver_args) eq 'ARRAY' ? $eff_driver_args->@* : () ), $first_src->{cmake_args}->@* ];
            }
        }
        my $need_detect = ( !defined($eff_driver) || $eff_driver eq '' || $eff_driver eq 'custom' ) && !defined( $xenofile->build_hook );
        if ($need_detect) {
            my $probe_dir = $work->{src};
            if ( ref($first_src) eq 'HASH' && defined $first_src->{subdir} && $first_src->{subdir} ne '' ) {
                my $cand = File::Spec->catdir( $work->{src}, grep { $_ ne '' } split m{[/\\]+}, $first_src->{subdir} );
                $probe_dir = $cand if -d $cand;
            }
            my $detected = $self->detect_driver( $probe_dir, undef );
            $eff_driver = $detected if defined $detected;
        }
        my $ctx = Xeno::Build::Context->new(
            abi         => $abi,
            host_abi    => $host_abi,
            name        => $xenofile->name,
            version     => $node->{version},
            kind        => $node->{kind} // $xenofile->kind,
            src_dir     => $work->{src},
            build_dir   => $work->{bld},
            stage_dir   => $work->{stage},
            xeno_dir    => $xeno_dir,
            options     => $node->{options} // {},
            deps        => $dep_receipts,
            tools       => $tool_receipts,
            env         => $env,
            jobs        => $jobs,
            cmd_runner  => $cmd_runner,
            builder     => $self,
            policies    => $node->{policies} // $eval->{policies} // {},
            receipt_env => $eval->{env} // {},
            pathenvs    => $node->{pathenvs} // $eval->{pathenvs} // {},
            driver      => $eff_driver,
            source      => $first_src
        );
        $ctx->add_cflags( ( $eval->{cflags}             // [] )->@* ) if ( $eval->{cflags}       // [] )->@*;
        $ctx->add_cxxflags( ( $eval->{cxxflags}         // [] )->@* ) if ( $eval->{cxxflags}     // [] )->@*;
        $ctx->add_ldflags( ( $eval->{ldflags}           // [] )->@* ) if ( $eval->{ldflags}      // [] )->@*;
        $ctx->add_include_dirs( ( $eval->{include_dirs} // [] )->@* ) if ( $eval->{include_dirs} // [] )->@*;
        my $fail_hint = sub ( $stage, $err ) {
            return '' unless defined $xenofile->fail_hook;
            my $msg  = defined($err) ? "$err" : '';
            my $info = { stage => $stage, message => $msg, error => $err, name => $xenofile->name, version => $node->{version} };
            my $hint = eval { $xenofile->fail_hook->( $ctx, $info ) };
            return ''                                                 if $@ || !defined $hint;
            $hint = join( "\n", grep { defined && $_ ne '' } @$hint ) if ref($hint) eq 'ARRAY';
            return ''                                                 if !defined($hint) || $hint eq '';
            $hint =~ s/\n+$/\n/;
            return "\nHint: " . $hint;
        };
        if ( ( $eff_driver // '' ) ne 'cmake' ) {
            if ( $ctx->option('asan') || $ctx->policy('build.sanitizer.address') ) {
                my $asan_flag = ( $abi->is_windows && !$abi->is_mingw ) ? '/fsanitize=address' : '-fsanitize=address';
                $ctx->add_cxflags($asan_flag);
                $ctx->add_ldflags('-fsanitize=address') unless $abi->is_windows && !$abi->is_mingw;
            }
            if ( $ctx->option('lto') || $ctx->policy('build.optimization.lto') ) {
                $ctx->add_cxflags('-flto') unless $abi->is_windows && !$abi->is_mingw;
            }
        }
        eval { $xenofile->prepare_hook->($ctx) }             if defined $xenofile->prepare_hook;
        die $@ . $fail_hint->( 'prepare', $@ )               if $@;
        eval { $xenofile->configure_hook->($ctx) }           if defined $xenofile->configure_hook;
        die $@ . $fail_hint->( 'configure', $@ )             if $@;
        $on_event->( 'log', $node, 'building artifacts...' ) if $on_event;
        my $build_stage = defined $xenofile->build_hook ? 'install' : 'build';
        my $build_ok    = eval {
            if ( defined $xenofile->build_hook ) {
                $xenofile->build_hook->($ctx);
            }
            elsif ( defined $eff_driver && $eff_driver ne 'custom' ) {
                $self->run_driver( $eff_driver, $ctx, $eff_driver_args );
            }
            elsif ( ( $node->{kind} // $xenofile->kind ) eq 'header_only' ) {
                $self->run_driver( 'header_only', $ctx );
            }
            elsif ( ( $node->{sources} // [] )->@* ) {
                my $fallback = $self->detect_driver( $ctx->src_dir, $ctx ) // 'archive';
                $self->run_driver( $fallback, $ctx, $eff_driver_args );
            }
            1;
        };
        die $@ . $fail_hint->( $build_stage, $@ ) unless $build_ok;
        $self->unnest_destdir( $work->{stage} );
        my $scanned = $self->scan_stage( $work->{stage}, $abi, $ctx->kind );
        if ( $abi->os eq 'openbsd' && $ctx->kind eq 'library' ) {
            for my $so ( $scanned->{shared_libs}->@* ) {
                my $base = basename($so);
                if ( $base =~ /\A(lib.+?\.so)\.\d+(?:\.\d+)*\z/ ) {
                    my $link = File::Spec->catfile( dirname($so), $1 );
                    symlink $base, $link unless -e $link;
                }
            }
        }
        $self->fixup_apple_rpaths( $ctx, $scanned->{shared_libs} );
        my sub _resolve_stage_path ( $stage, $p ) {
            return undef unless defined($p) && $p ne '';
            return $stage                    if $p eq '.';
            return File::Spec->canonpath($p) if File::Spec->file_name_is_absolute($p);
            return File::Spec->catdir( $stage, grep { $_ ne '' && $_ ne '.' } split m{[/\\]+}, $p );
        }
        my %resolved_env;
        my $raw_renv = $ctx->receipt_env;
        for my ( $ek, $ev )( $raw_renv->%* ) {
            if ( ref($ev) eq 'ARRAY' ) {
                my @abs = grep {defined} map { _resolve_stage_path( $work->{stage}, $_ ) } $ev->@*;
                $resolved_env{$ek} = [ Xeno::Util::dedup_first(@abs) ] if @abs;
            }
            elsif ( $ctx->is_pathenv($ek) ) {
                my $abs = _resolve_stage_path( $work->{stage}, $ev );
                $resolved_env{$ek} = $abs if defined $abs;
            }
            else {
                $resolved_env{$ek} = $ev;
            }
        }
        my @explicit_libs = ( ( $eval->{explicit_libs} // [] )->@*, $ctx->libs );
        my @base_libs     = @explicit_libs ? @explicit_libs : $scanned->{libs}->@*;
        my @sys_libs      = ( ( $eval->{syslinks} // [] )->@*, $ctx->syslinks );
        my @lg            = map { ref($_) eq 'ARRAY' ? [ $_->@* ] : $_ } ( ( $eval->{link_groups} // [] )->@*, $ctx->link_groups );
        my @rec_deps      = Xeno::Util::dedup_first( @$dep_digests, map { $_->digest } grep { defined $_->digest } @$dep_receipts );
        my $draft         = Xeno::Receipt->new(
            name              => $xenofile->name,
            version           => $node->{version},
            kind              => $ctx->kind,
            source            => 'sandbox',
            provider          => $node->{provider} // 'xeno',
            abi_key           => $abi->abi_key( $ctx->kind ),
            digest            => $digest,
            xeno_hash         => $eff_xeno_hash,
            commit            => $commit,
            prefix            => $work->{stage},
            bin_dirs          => [ Xeno::Util::dedup_first( $ctx->bin_dirs,     $scanned->{bin_dirs}->@* ) ],
            include_dirs      => [ Xeno::Util::dedup_first( $ctx->include_dirs, $scanned->{include_dirs}->@* ) ],
            lib_dirs          => [ Xeno::Util::dedup_first( $ctx->lib_dirs,     $scanned->{lib_dirs}->@* ) ],
            pkgconfig_dirs    => $scanned->{pkgconfig_dirs},
            cmake_prefix_dirs => $scanned->{cmake_prefix_dirs},
            cflags            => [ Xeno::Util::dedup_first( ( $eval->{cflags} // [] )->@*, $ctx->cflags ) ],
            defines           => [ Xeno::Util::dedup_first( ( $eval->{defines} // [] )->@*, $ctx->defines ) ],
            ldflags           => [ Xeno::Util::dedup_first( ( $eval->{ldflags} // [] )->@*, $ctx->ldflags ) ],
            frameworks        => [ Xeno::Util::dedup_first( ( $eval->{frameworks} // [] )->@*, $ctx->frameworks ) ],
            libs              => [ Xeno::Util::dedup_last( @base_libs, @sys_libs ) ],
            link_groups       => \@lg,
            shared_libs       => [ Xeno::Util::dedup_first( $ctx->shared_libs, $scanned->{shared_libs}->@* ) ],
            static_libs       => [ Xeno::Util::dedup_last( $ctx->static_libs, $scanned->{static_libs}->@* ) ],
            options           => $node->{options} // {},
            dependencies      => \@rec_deps,
            env               => \%resolved_env,
            components        => $node->{components} // $eval->{components} // {}
        );
        if ( defined $xenofile->test_hook && !$opts{skip_test} ) {
            $on_event->( 'log', $node, 'running test verification...' ) if $on_event;
            my $test_ctx = Xeno::Build::Context->new(
                abi         => $abi,
                host_abi    => $host_abi,
                name        => $xenofile->name,
                version     => $node->{version},
                kind        => $ctx->kind,
                src_dir     => $work->{src},
                build_dir   => $work->{bld},
                stage_dir   => $work->{stage},
                prefix      => $work->{stage},
                xeno_dir    => $xeno_dir,
                options     => $node->{options} // {},
                deps        => $dep_receipts,
                tools       => $tool_receipts,
                env         => $draft->build_env($env),
                jobs        => $jobs,
                cmd_runner  => $cmd_runner,
                builder     => $self,
                policies    => $node->{policies} // $eval->{policies} // {},
                receipt_env => $ctx->receipt_env,
                pathenvs    => $ctx->pathenvs,
                receipt     => $draft,
                driver      => $eff_driver,
                source      => $first_src,
                strict_test => ( $opts{strict_test} // false )
            );
            my $test_ok = eval { $xenofile->test_hook->($test_ctx); 1 };
            die $@ . $fail_hint->( 'test', $@ ) unless $test_ok;
        }
        return $store->promote( $work->{stage}, $draft, force => $opts{force} );
    }

    sub _collect_dep_receipts ( $root_key, $plan, $receipts ) {
        my ( %seen, @deps, @queue );
        $seen{$root_key} = true;
        for my $e ( ( $plan->{nodes}{$root_key}{edges} // [] )->@* ) {
            next unless $e->{role} eq 'target';
            push @queue, $e->{key};
        }
        while ( my $ek = shift @queue ) {
            next if $seen{$ek}++;
            if ( defined( my $r = $receipts->{$ek} ) ) {
                my $node  = $plan->{nodes}{$ek};
                my @comps = ( $node->{spec} && $node->{spec}->has_components ) ? $node->{spec}->components : ();
                if ( !@comps && $r->has_components ) {
                    @comps = ( $node->{default_components} // [] )->@*;
                }
                $r = $r->for_components(@comps) if @comps && $r->has_components;
                push @deps, $r;
            }
            for my $te ( ( $plan->{nodes}{$ek}{edges} // [] )->@* ) {
                next unless $te->{role} eq 'target' && !$te->{private};
                push @queue, $te->{key};
            }
        }
        return @deps;
    }

    sub _collect_tool_receipts ( $root_key, $plan, $receipts ) {
        my ( %seen, @tools, @queue );
        for my $e ( ( $plan->{nodes}{$root_key}{edges} // [] )->@* ) {
            next unless $e->{role} eq 'tool';
            push @queue, $e->{key};
        }
        while ( my $tk = shift @queue ) {
            next if $seen{$tk}++;
            push @tools, $receipts->{$tk} if defined $receipts->{$tk};
            for my $e ( ( $plan->{nodes}{$tk}{edges} // [] )->@* ) {
                push @queue, $e->{key};
            }
        }
        return @tools;
    }

    method build_plan ( $plan, %opts ) {
        die "build_plan() expects a resolver plan hashref\n" unless ref($plan) eq 'HASH' && ref( $plan->{order} ) eq 'ARRAY';
        my $pin_roots         = exists $opts{pin_roots} ? $opts{pin_roots} : true;
        my $host_abi          = $plan->{host_abi} // Xeno::ABI->host_abi;
        my $on_event          = $opts{on_event};
        my $parallel_packages = $opts{parallel_packages} // $ENV{XENO_PARALLEL_PACKAGES} // 1;
        my %receipts;
        my $run_one = sub ($key) {
            my $node   = $plan->{nodes}{$key};
            my $action = $node->{action};
            if ( $action eq 'reuse_store' ) {
                $on_event->( 'pass', $node, 'cached' ) if $on_event;
                return $node->{receipt};
            }
            if ( $action eq 'reuse_system' ) {
                $on_event->( 'pass', $node, 'system' ) if $on_event;
                return $node->{receipt};
            }
            my @dep_receipts  = _collect_dep_receipts( $key, $plan, \%receipts );
            my @tool_receipts = _collect_tool_receipts( $key, $plan, \%receipts );
            if ( $action eq 'provider_install' ) {
                $on_event->( 'start', $node, "installing via $node->{provider}" ) if $on_event;
                die "No provider_installer configured for '$node->{provider}::$node->{name}'\n" unless defined $provider_installer;
                my $r = eval { $provider_installer->( $node, \@dep_receipts, \@tool_receipts ) };
                if ( my $err = $@ ) {
                    $on_event->( 'fail', $node, 'failed' ) if $on_event;
                    die $err;
                }
                $r = $store->register_external($r)   if defined($r) && $r isa Xeno::Receipt && $r->source eq 'sandbox' && !defined( $r->digest );
                $on_event->( 'pass', $node, 'done' ) if $on_event;
                return $r;
            }
            if ( $action eq 'build' ) {
                if ( !$opts{force} && defined( $node->{digest} ) && ( $opts{binary_caches} || $store->binary_caches ) ) {
                    my $cached = eval {
                        $store->fetch_from_cache(
                            name    => $node->{name},
                            version => $node->{version},
                            abi_key => $node->{abi_key},
                            digest  => $node->{digest},
                            caches  => $opts{binary_caches},
                            pin     => false
                        );
                    };
                    if ( defined $cached ) {
                        $on_event->( 'pass', $node, 'binary-cache' ) if $on_event;
                        return $cached;
                    }
                }
                $on_event->( 'start', $node, 'building' ) if $on_event;
                my $r = eval {
                    $self->build_node(
                        $node,
                        host_abi      => $host_abi,
                        dep_receipts  => \@dep_receipts,
                        tool_receipts => \@tool_receipts,
                        on_event      => $on_event,
                        force         => $opts{force},
                        skip_test     => $opts{skip_test},
                        strict_test   => $opts{strict_test}
                    );
                };
                if ( my $err = $@ ) {
                    $on_event->( 'fail', $node, 'failed' ) if $on_event;
                    die $err;
                }
                $on_event->( 'pass', $node, 'done' ) if $on_event;
                return $r;
            }
            die "Unsupported plan action '$action' for '$node->{name}'\n";
        };
        if ( $parallel_packages <= 1 || defined($cmd_runner) || Xeno::Util::is_windows_os($^O) || $plan->{order}->@* <= 1 ) {
            for my $key ( $plan->{order}->@* ) {
                $receipts{$key} = $run_one->($key);
            }
        }
        else {
            require POSIX;
            my @pending;
            for my $key ( $plan->{order}->@* ) {
                my $node = $plan->{nodes}{$key};
                my $act  = $node->{action};
                if ( $act eq 'reuse_store' || $act eq 'reuse_system' ) {
                    $receipts{$key} = $run_one->($key);
                }
                elsif ( $act eq 'build' && !$opts{force} && defined( $node->{digest} ) && ( $opts{binary_caches} || $store->binary_caches ) ) {
                    my $cached = eval {
                        $store->fetch_from_cache(
                            name    => $node->{name},
                            version => $node->{version},
                            abi_key => $node->{abi_key},
                            digest  => $node->{digest},
                            caches  => $opts{binary_caches},
                            pin     => false
                        );
                    };
                    if ( defined $cached ) {
                        $on_event->( 'pass', $node, 'binary-cache' ) if $on_event;
                        $receipts{$key} = $cached;
                    }
                    else {
                        push @pending, $key;
                    }
                }
                else {
                    push @pending, $key;
                }
            }
            my %active;
            my $first_err;
            while ( @pending || %active ) {
                if ( !$first_err ) {
                    my @still;
                    for my $key (@pending) {
                        my @deps  = map   { $_->{key} } ( $plan->{nodes}{$key}{edges} // [] )->@*;
                        my $ready = !grep { !exists $receipts{$_} } @deps;
                        if ( $ready && scalar( keys %active ) < $parallel_packages ) {
                            my $node = $plan->{nodes}{$key};
                            $on_event->( 'start', $node, ( $node->{action} eq 'build' ? 'building' : "installing via $node->{provider}" ) )
                                if $on_event;
                            pipe( my $rh, my $wh ) or die "pipe failed: $!\n";
                            my $pid = fork();
                            die "fork failed: $!\n" unless defined $pid;
                            if ( $pid == 0 ) {
                                close $rh;
                                my $res_r = eval {
                                    my @dep_r  = _collect_dep_receipts( $key, $plan, \%receipts );
                                    my @tool_r = map { $receipts{ $_->{key} } } grep { $_->{role} eq 'tool' } ( $node->{edges} // [] )->@*;
                                    if ( $node->{action} eq 'provider_install' ) {
                                        die "No provider_installer configured for '$node->{provider}::$node->{name}'\n"
                                            unless defined $provider_installer;
                                        my $pr = $provider_installer->( $node, \@dep_r, \@tool_r );
                                        $pr = $store->register_external($pr)
                                            if defined($pr) && $pr isa Xeno::Receipt && $pr->source eq 'sandbox' && !defined( $pr->digest );
                                        $pr;
                                    }
                                    else {
                                        $self->build_node(
                                            $node,
                                            host_abi      => $host_abi,
                                            dep_receipts  => \@dep_r,
                                            tool_receipts => \@tool_r,
                                            force         => $opts{force},
                                            skip_test     => $opts{skip_test},
                                            strict_test   => $opts{strict_test}
                                        );
                                    }
                                };
                                if ( my $err = $@ ) {
                                    print {$wh} Xeno::Util::encode_json( { ok => false, error => "$err" }, utf8 => true, pretty => false );
                                    close $wh;
                                    POSIX::_exit(1);
                                }
                                print {$wh} Xeno::Util::encode_json( { ok => true, receipt => $res_r->to_hash }, utf8 => true, pretty => false );
                                close $wh;
                                POSIX::_exit(0);
                            }
                            close $wh;
                            $active{$pid} = { key => $key, rh => $rh };
                        }
                        else {
                            push @still, $key;
                        }
                    }
                    @pending = @still;
                }
                last unless %active;
                my $done_pid = waitpid( -1, 0 );
                last if $done_pid <= 0;
                my $status = $?;
                my $job    = delete $active{$done_pid} or next;
                local $/;
                my $payload = readline( $job->{rh} ) // '';
                close $job->{rh};
                my $msg  = eval { Xeno::Util::decode_json( $payload, utf8 => true ) };
                my $node = $plan->{nodes}{ $job->{key} };

                if ( $status == 0 && ref($msg) eq 'HASH' && $msg->{ok} && ref( $msg->{receipt} ) eq 'HASH' ) {
                    $receipts{ $job->{key} } = Xeno::Receipt->from_hash( $msg->{receipt} );
                    $on_event->( 'pass', $node, 'done' ) if $on_event;
                }
                else {
                    $on_event->( 'fail', $node, 'failed' ) if $on_event;
                    $first_err //= ( ref($msg) eq 'HASH' && defined $msg->{error} ) ? $msg->{error} : "Parallel build failed for '$node->{name}'\n";
                    @pending = ();
                }
            }
            die $first_err if defined $first_err;
        }
        if ($pin_roots) {
            for my $rk ( ( $plan->{roots} // [] )->@* ) {
                my $r = $receipts{$rk} // next;
                next unless $r->source eq 'sandbox' && defined $r->digest;
                $store->pin_root( $r, spec => defined( $plan->{nodes}{$rk}{spec} ) ? "$plan->{nodes}{$rk}{spec}" : $r->name );
            }
        }
        return { plan => $plan, receipts => \%receipts, roots => [ map { $receipts{$_} } ( $plan->{roots} // [] )->@* ] };
    }
};
#
1;
