use v5.40;
use experimental qw[class builtin];
#
class Xeno::Resolver v0.0.3 {
    use builtin qw[load_module];
    use Xeno::ABI;
    use Xeno::Capabilities;
    use Xeno::Probe;
    use Xeno::Recipe;
    use Xeno::Repo;
    use Xeno::Spec;
    use Xeno::Store;
    use Xeno::Version;
    use Xeno::Version::Constraint;
    use Xeno::Util qw[values_equal];
    #
    field $store                : param : reader //= Xeno::Store->new;
    field $host_abi             : param : reader //= Xeno::ABI->host_abi;
    field $target_abi           : param : reader //= $host_abi;
    field $no_system            : param : reader //= ( $ENV{XENO_NO_SYSTEM} ? true : false );
    field $dist_dirs            : param = undef;
    field $xeno_dirs            : param = undef;
    field $repo_dir             : param = undef;
    field $dist_xeno_dirs       : param = undef;
    field $repo                 : param = undef;
    field $probe_opts           : param = {};
    field $provider_resolver    : param = undef;
    field $fallback_providers   : param : reader = [];
    field $providers_map        : param = {};
    field $capabilities         : param : reader //= Xeno::Capabilities->new( host_abi => $host_abi );
    field $preflight            : param = true;
    field $auto_bootstrap_tools : param = true;
    field $prune_reused_tools   : param = true;
    field $force_roots          : param = false;
    field $cmd_runner           : param = undef;
    #
    my %SYSTEM_MUTATING_PROVS = map { $_ => true } qw[apt brew dnf yum pacman apk zypper pkg winget];
    my %PROBE_PROVS           = map { $_ => true } qw[pkgconfig cmake alien system];
    my %EXTERNAL_PROVS        = map { $_ => true } qw[xrepo vcpkg conan conda scoop github cargo nuget pip uv go npm bun nix];
    my %TOOL_BOOTSTRAP        = (
        uv         => [ [ 'github', 'astral-sh/uv' ], [ 'scoop', 'uv' ], [ 'conda', 'uv' ] ],
        micromamba => [ [ 'github', 'mamba-org/micromamba-releases' ], [ 'scoop', 'micromamba' ] ],
        bun        => [ [ 'github', 'oven-sh/bun' ], [ 'scoop', 'bun' ] ],
        conan      => [ [ 'uv', 'conan' ], [ 'conda', 'conan' ], [ 'scoop', 'conan' ] ],
        cmake      => [ [ 'github', 'Kitware/CMake' ], [ 'xrepo', 'cmake' ], [ 'conda', 'cmake' ], [ 'scoop', 'cmake' ] ],
        ninja      => [ [ 'github', 'ninja-build/ninja' ], [ 'xrepo', 'ninja' ], [ 'conda', 'ninja' ], [ 'scoop', 'ninja' ] ],
        zig        => [ [ 'github', 'ziglang/zig' ], [ 'scoop', 'zig' ], [ 'conda', 'zig' ] ],
        xmake      => [ [ 'github', 'xmake-io/xmake' ], [ 'scoop', 'xmake' ], [ 'conda', 'xmake' ] ],
        xrepo      => [ [ 'github', 'xmake-io/xmake' ], [ 'scoop', 'xmake' ], [ 'conda', 'xmake' ] ],
        meson      => [ [ 'uv', 'meson' ], [ 'conda', 'meson' ], [ 'scoop', 'meson' ], [ 'xrepo', 'meson' ] ],
        go         => [ [ 'xrepo', 'go' ], [ 'conda', 'go' ], [ 'scoop', 'go' ] ],
        cargo      => [ [ 'xrepo', 'rust' ], [ 'conda', 'rust' ], [ 'scoop', 'rustup' ] ],
        git        => [ [ 'scoop', 'git' ], [ 'conda', 'git' ] ],
        vcpkg      => [ [ 'scoop', 'vcpkg' ], [ 'xrepo', 'vcpkg' ] ]
    );
    my %PROVIDER_TOOL = (
        go         => 'go',
        cargo      => 'cargo',
        uv         => 'uv',
        pip        => 'uv',
        xrepo      => 'xrepo',
        xmake      => 'xmake',
        conan      => 'conan',
        conda      => 'micromamba',
        mamba      => 'micromamba',
        micromamba => 'micromamba',
        vcpkg      => 'vcpkg',
        npm        => 'npm',
        bun        => 'bun'
    );
    #
    ADJUST {
        die "Resolver 'target_abi' must be a Xeno::ABI\n" unless $target_abi isa Xeno::ABI;
        die "Resolver 'host_abi' must be a Xeno::ABI\n"   unless $host_abi isa Xeno::ABI;
        die "Resolver 'store' must be a Xeno::Store\n"    unless $store isa Xeno::Store;
    }
    my sub node_key ( $name, $role, $abi ) {
        my $ak = $role eq 'tool' ? $abi->abi_key('binary') : $abi->abi_key('library');
        return "$name\0$role\0$ak";
    }
    my sub req_is_explicit_xenofile ($req) { defined $req->{provider} && ( $req->{provider} eq 'xeno' || $req->{provider} eq 'dist' ) }

    method repo () {
        return $repo if defined $repo;
        if ( defined $repo_dir && $repo_dir eq '' ) {
            return undef unless defined $xeno_dirs;
            return $repo = Xeno::Repo->new( local_dirs => $xeno_dirs, use_default_paths => false );
        }
        return $repo = Xeno::Repo->new( ( defined $xeno_dirs ? ( local_dirs => $xeno_dirs ) : () ) );
    }

    method known_providers () {
        return Xeno::Provider->known_ids;
    }

    method _canonical_provider ($id) {
        return undef unless defined $id && $id ne '';
        my $k    = lc($id);
        my $meta = Xeno::Provider->meta_for($k);
        return $meta ? $meta->{id} : $k;
    }

    method get_provider ($id) {
        my $raw_key = lc($id);
        return $providers_map->{$raw_key} if exists $providers_map->{$raw_key};
        my $key = $self->_canonical_provider($raw_key);
        return $providers_map->{$key} if exists $providers_map->{$key};
        my $cls = Xeno::Provider->class_for($key) // die "Unknown provider '$id'\n";
        builtin::load_module($cls);
        return $providers_map->{$key} = $cls->new( store => $store, ( defined($cmd_runner) ? ( cmd_runner => $cmd_runner ) : () ) );
    }

    method list_providers (%opts) {
        my $target_os = $opts{os}  // $target_abi->os;
        my $show_all  = $opts{all} // false;
        my @out;
        for my $id ( $self->known_providers ) {
            if ( $id eq 'xeno' || $id eq 'dist' ) {
                push @out,
                    { id => $id, available => true, supported_on_os => true, supported_oses => [], system_mutating => false, supports_cross => true };
                next;
            }
            if ( $id eq 'pkgconfig' || $id eq 'cmake' || $id eq 'system' ) {
                push @out,
                    { id => $id, available => true, supported_on_os => true, supported_oses => [], system_mutating => false, supports_cross => true };
                next;
            }
            my $p = eval { $self->get_provider($id) };
            next unless defined $p;
            my $os_ok = $p->supports_os($target_os);
            next if !$show_all && !$os_ok;
            push @out,
                {
                id              => $p->id,
                available       => ( $os_ok && $p->available ) ? true : false,
                supported_on_os => $os_ok                      ? true : false,
                supported_oses  => [ $p->supported_oses ],
                system_mutating => $p->is_system_mutating ? true : false,
                supports_cross  => $p->supports_cross     ? true : false
                };
        }
        return @out;
    }

    method _make_probe ($abi) {
        return Xeno::Probe->new( target_abi => $abi, host_abi => $host_abi, $probe_opts->%* );
    }

    method _find_xenofile ( $name, $provider ) {
        my %find_opts = (
            ( defined $dist_dirs      ? ( dist_dirs      => $dist_dirs )      : () ),
            ( defined $dist_xeno_dirs ? ( dist_xeno_dirs => $dist_xeno_dirs ) : () ),
            ( defined $xeno_dirs      ? ( xeno_dirs      => $xeno_dirs )      : () ),
            ( defined $repo_dir       ? ( repo_dir       => $repo_dir )       : ( defined $repo ? ( repo_dir => '' ) : () ) )
        );
        return Xeno::Recipe->find_xenofile( $name, %find_opts, dist => true ) if defined $provider && $provider eq 'dist';
        my $found = Xeno::Recipe->find_xenofile( $name, %find_opts );
        return $found if defined $found;
        return undef  if defined $repo_dir && $repo_dir eq '' && !defined $repo;
        my $rp = $self->repo;
        return $rp ? $rp->find_xenofile($name) : undef;
    }

    method _find_store_match ( $name, $abi, $constraint, $explicit_opts = {}, $provider_filter = undef ) {
        $explicit_opts //= {};
        my @entries = $store->list_installed($name);
        my @matches;
        for my $entry (@entries) {
            my $r = $entry->{receipt};
            if ( defined $provider_filter ) {
                my $want_p = $self->_canonical_provider($provider_filter);
                my $got_p  = $self->_canonical_provider( $r->provider // '' ) // '';
                next unless $got_p eq $want_p;
            }
            my $want = $abi->abi_key( $r->kind );
            next unless ( $r->abi_key // '' ) eq $want;
            if ( defined $constraint ) {
                next unless defined $r->version && eval { $constraint->satisfies( $r->version ) };
            }

            # Check explicit options against stored receipt options
            my $ropts   = $r->options // {};
            my $opts_ok = true;
            for my ( $k, $v )( $explicit_opts->%* ) {
                if ( !exists $ropts->{$k} || !values_equal( $ropts->{$k}, $v ) ) {
                    $opts_ok = false;
                    last;
                }
            }
            next unless $opts_ok;
            push @matches, $r;
        }
        return undef unless @matches;
        @matches = sort {
            ( eval { Xeno::Version::compare( $b->version // '0', $a->version // '0' ) } // 0 )
        } @matches;
        return $matches[0];
    }

    method _probe_xenofile_fetch_hook ( $xenofile, $abi, $spec, $options = {}, $kind = undef ) {
        return undef unless defined $xenofile && defined $xenofile->fetch_hook;
        return undef if $abi->is_cross($host_abi) && !( defined $abi->sysroot && $abi->sysroot ne '' );
        my ( $coerced, $explicit ) = eval { $xenofile->coerce_options( $options // {}, $abi, $host_abi ) };
        return undef unless defined $coerced;
        my $ctx = Xeno::Recipe::Context->new(
            xenofile         => $xenofile,
            abi              => $abi,
            host_abi         => $host_abi,
            options          => $coerced,
            explicit_options => $explicit
        );
        my $res = eval { $xenofile->fetch_hook->( $ctx, { spec => $spec } ) };
        return undef unless ref($res) eq 'HASH';
        my $k = $res->{kind} // $kind // $xenofile->kind;
        my $r = Xeno::Receipt->new(
            name              => $spec->name,
            version           => $res->{version},
            kind              => $k,
            source            => 'system',
            provider          => 'system',
            abi_key           => $abi->abi_key($k),
            prefix            => $res->{prefix},
            bin_dirs          => $res->{bin_dirs}          // $res->{bindirs}     // [],
            include_dirs      => $res->{include_dirs}      // $res->{includedirs} // [],
            lib_dirs          => $res->{lib_dirs}          // $res->{linkdirs}    // [],
            pkgconfig_dirs    => $res->{pkgconfig_dirs}    // [],
            cmake_prefix_dirs => $res->{cmake_prefix_dirs} // [],
            cflags            => $res->{cflags}            // [],
            defines           => $res->{defines}           // [],
            ldflags           => $res->{ldflags}           // [],
            frameworks        => $res->{frameworks}        // [],
            libs              => $res->{libs}              // $res->{links} // [],
            shared_libs       => $res->{shared_libs}       // [],
            static_libs       => $res->{static_libs}       // []
        );
        my $probe = $self->_make_probe($abi);
        return $probe->_receipt_satisfies( $r, $spec, allow_unverified_options => true ) ? $r : undef;
    }

    method _probe_readonly_extsources ( $xenofile, $abi, $spec, $options = {} ) {
        return undef unless defined $xenofile;
        my @exts;
        eval { @exts = $xenofile->resolve_extsources( $abi, host_abi => $host_abi, options => $options ); 1 } or return undef;
        my %readonly = map { $_ => true } qw[pkgconfig cmake alien system];
        my $probe    = $self->_make_probe($abi);
        for my $ext (@exts) {
            my $ep = $ext->provider // '';
            next unless $readonly{$ep};
            my $q   = ( defined($spec) && $spec->has_version && !$ext->has_version ) ? $ext->with_overrides( version => $spec->version ) : $ext;
            my $hit = eval { $probe->probe( $q, kind => $xenofile->kind, allow_unverified_options => true ) };
            return $hit if defined $hit;
        }
        return undef;
    }

    method probe_satisfied ( $spec, $abi, %opts ) {
        if ( my $cached = $self->_find_store_match( $spec->name, $abi, $spec->version, $spec->options ) ) {
            return $cached;
        }
        return undef if $no_system;
        my $xenofile = $opts{xenofile};
        if ( !defined $xenofile && !$spec->has_provider ) {
            my $rp = $self->_find_xenofile( $spec->name, undef );
            $xenofile = defined $rp ? eval { Xeno::Recipe->load_file($rp) } : undef;
        }
        my $kind  = $opts{kind} // ( defined($xenofile) ? $xenofile->kind : 'library' );
        my $probe = $self->_make_probe($abi);
        if ( my $direct = eval { $probe->probe( $spec, kind => $kind ) } ) {
            return $direct;
        }
        if ( defined $xenofile && !$spec->has_provider ) {
            my $hit = $self->_probe_readonly_extsources( $xenofile, $abi, $spec, $spec->options )
                // $self->_probe_xenofile_fetch_hook( $xenofile, $abi, $spec, $spec->options, $kind );
            return $hit if defined $hit;
        }
        return undef;
    }

    method _evaluate_xenofile_auto ( $xenofile, $abi, $chosen_ver, $con, $exp_opts = {} ) {
        $exp_opts //= {};
        my $eval  = $xenofile->evaluate( $abi, host_abi => $host_abi, version => $chosen_ver, constraint => $con, options => $exp_opts );
        my $ospec = $xenofile->options_spec // {};
        my $cur   = ( ref($eval) eq 'HASH' ? $eval->{options}          : undef ) // {};
        my $exp   = ( ref($eval) eq 'HASH' ? $eval->{explicit_options} : undef ) // {};
        my %auto_ov;
        for my $k ( sort keys $ospec->%* ) {
            next unless ( $ospec->{$k}{type} // '' ) eq 'tristate' && ( $cur->{$k} // '' ) eq 'auto' && !$exp->{$k};
            my ($req) = grep { $_->name eq $k } ( ( $eval->{requires} // [] )->@*, ( $eval->{recommends} // [] )->@* );
            $req //= Xeno::Spec->parse($k);
            my $found = defined( $self->probe_satisfied( $req, $abi ) );
            $auto_ov{$k} = $found ? 'on' : 'off';
        }
        return %auto_ov ?
            $xenofile->evaluate( $abi, host_abi => $host_abi, version => $chosen_ver, constraint => $con, options => { %$exp_opts, %auto_ov } ) :
            $eval;
    }

    method info ( $spec_or_str, %opts ) {
        my $spec       = $spec_or_str isa Xeno::Spec ? $spec_or_str : Xeno::Spec->parse($spec_or_str);
        my $abi        = $opts{abi} // $target_abi;
        my $name       = $spec->name;
        my $prov       = $spec->provider;
        my $canon_prov = $self->_canonical_provider($prov);
        my $kind       = $opts{kind} // 'library';

        # 1. Explicit read-only probe providers (plus MetaCPAN lookup for alien::)
        if ( defined $canon_prov && $PROBE_PROVS{$canon_prov} ) {
            my $probe   = $self->_make_probe($abi);
            my $receipt = $probe->probe( $spec, kind => $kind, allow_unverified_options => true );
            return {
                name        => $name,
                version     => $receipt->version,
                kind        => $receipt->kind,
                source      => 'system',
                provider    => $receipt->provider,
                installed   => true,
                receipt     => $receipt->to_hash,
                abi         => $abi->to_hash,
                description => $receipt->description,
                homepage    => $receipt->homepage,
                license     => $receipt->license,
                authors     => [ $receipt->authors ]
                }
                if defined $receipt;
            if ( $canon_prov eq 'alien' ) {
                my $ap = eval { $self->get_provider('alien') };
                if ( defined $ap && ( my $ar = $ap->info( $spec, abi => $abi, %opts ) ) ) {
                    my $stored  = $self->_find_store_match( $name, $abi, $spec->version, $spec->options );
                    my $is_inst = ( defined $stored && ( $stored->provider // '' ) eq 'alien' ) ? true : false;
                    $ar = $stored if $is_inst;
                    return {
                        name        => $ar->name,
                        version     => $ar->version,
                        description => $ar->description,
                        homepage    => $ar->homepage,
                        license     => $ar->license,
                        authors     => [ $ar->authors ],
                        kind        => $ar->kind,
                        source      => $ar->source,
                        provider    => 'alien',
                        installed   => $is_inst,
                        receipt     => $ar->to_hash,
                        abi         => $abi->to_hash,
                        installdir  => $ar->prefix
                    };
                }
            }
            die "Provider '${prov}::' could not locate compatible '$spec' for ABI '$abi'\n";
        }

        # Explicit external sandbox providers or system package managers
        if ( defined $canon_prov && ( $EXTERNAL_PROVS{$canon_prov} || $SYSTEM_MUTATING_PROVS{$canon_prov} ) ) {
            my $injected = exists $providers_map->{$prov} || exists $providers_map->{$canon_prov};
            my $p        = $self->get_provider($prov);
            die "Provider '$prov' is not available on this host\n" unless $injected || $p->available;
            die "System provider '$prov' cannot target '$abi' from '$host_abi'\n" if $p->is_system_mutating && $abi->is_cross($host_abi);
            my $receipt = $p->info( $spec, abi => $abi, %opts );
            die "Package '" . $spec->to_string . "' not found via provider '$prov'\n" unless defined $receipt;
            my $is_installed = false;
            my $stored       = $self->_find_store_match( $name, $abi, $spec->version, $spec->options, $canon_prov );

            if ( defined $stored ) {
                $is_installed = true;
                $receipt      = $stored;
            }
            return {
                name        => $receipt->name,
                version     => $receipt->version,
                kind        => $receipt->kind,
                source      => $receipt->source,
                provider    => $canon_prov,
                installed   => $is_installed,
                receipt     => $receipt->to_hash,
                abi         => $abi->to_hash,
                installdir  => $receipt->prefix,
                description => $receipt->description,
                homepage    => $receipt->homepage,
                license     => $receipt->license,
                authors     => [ $receipt->authors ]
            };
        }

        # Check for a xenofile
        my $xenofile_path = $self->_find_xenofile( $name, $prov );
        my $xenofile      = defined $xenofile_path ? eval { Xeno::Recipe->load_file($xenofile_path) } : undef;
        if ( defined $xenofile ) {
            my $con          = $spec->version;
            my @all_versions = $xenofile->available_versions;
            my ( $coerced_probe, $exp_probe ) = eval { $xenofile->coerce_options( $spec->options, $abi, $host_abi ) };
            my $probe_ctx = $coerced_probe ?
                Xeno::Recipe::Context->new(
                xenofile         => $xenofile,
                abi              => $abi,
                host_abi         => $host_abi,
                options          => $coerced_probe,
                explicit_options => $exp_probe
                ) :
                undef;
            my $chosen_ver = eval                  { $xenofile->select_version( $con, $probe_ctx ) };
            my $eval = defined($chosen_ver) ? eval { $self->_evaluate_xenofile_auto( $xenofile, $abi, $chosen_ver, $con, $spec->options ) } : undef;
            my $slot_dir;
            my $is_installed = false;
            my $receipt_hash;

            if ( defined $eval ) {
                my $dig = $store->compute_digest(
                    name         => $xenofile->name,
                    version      => $eval->{version},
                    kind         => $xenofile->kind,
                    xeno_hash    => $eval->{xeno_hash} // $xenofile->xeno_hash,
                    abi          => $abi,
                    options      => $eval->{options},
                    dependencies => []
                );
                my $cand_slot = $store->slot_dir(
                    name    => $xenofile->name,
                    version => $eval->{version},
                    abi_key => $abi->abi_key( $xenofile->kind ),
                    digest  => $dig
                );
                if ( $store->has_slot($cand_slot) ) {
                    $is_installed = true;
                    $slot_dir     = $cand_slot;
                    $receipt_hash = eval { $store->load_receipt($cand_slot)->to_hash };
                }
            }
            if ( !$is_installed ) {
                my $eff_opts = $eval ? $eval->{options} : $spec->options;
                my $stored   = $self->_find_store_match( $name, $abi, $con, $eff_opts )
                    // $self->_find_store_match( $name, $abi, $con, $spec->options );
                if ( defined $stored ) {
                    $is_installed = true;
                    $slot_dir     = $stored->prefix;
                    $receipt_hash = $stored->to_hash;
                }
            }
            my $src = $eval ? ( ( $eval->{sources} // [] )->[0] // {} ) : {};
            return {
                name               => $xenofile->name,
                description        => $xenofile->description,
                homepage           => $xenofile->homepage,
                license            => $xenofile->license,
                authors            => [ $xenofile->authors ],
                kind               => $xenofile->kind,
                provider           => ( $prov // 'xeno' ),
                installed          => $is_installed ? true                                                 : false,
                driver             => $eval         ? ( $eval->{driver} // $xenofile->driver // 'custom' ) : ( $xenofile->driver // 'custom' ),
                file               => $xenofile_path,
                xeno_hash          => $eval ? ( $eval->{xeno_hash} // $xenofile->xeno_hash ) : $xenofile->xeno_hash,
                git_url            => $xenofile->git_url,
                version            => $chosen_ver // ( @all_versions ? $all_versions[0] : undef ),
                versions           => \@all_versions,
                abi                => $abi->to_hash,
                source_info        => $src,
                option_schema      => $xenofile->options_spec,
                options            => $eval ? $eval->{options} : {},
                requires           => [ map { $_->to_string } ( $eval ? $eval->{requires}->@*      : () ) ],
                requires_tool      => [ map { $_->to_string } ( $eval ? $eval->{requires_tool}->@* : () ) ],
                extsources         => [ map { $_->to_string } ( $eval ? $eval->{extsources}->@*    : () ) ],
                syslinks           => $eval ? $eval->{libs}       : [],
                frameworks         => $eval ? $eval->{frameworks} : [],
                policies           => $eval ? $eval->{policies}   : {},
                components         => [ $xenofile->declared_components ],
                default_components => [ $xenofile->default_components ],
                installdir         => $slot_dir,
                receipt            => $receipt_hash
            };
        }

        # Store direct match
        if ( my $stored = $self->_find_store_match( $name, $abi, $spec->version, $spec->options ) ) {
            return {
                name       => $stored->name,
                version    => $stored->version,
                kind       => $stored->kind,
                source     => $stored->source,
                provider   => $stored->provider,
                installed  => true,
                installdir => $stored->prefix,
                abi        => $abi->to_hash,
                receipt    => $stored->to_hash
            };
        }

        # Read-only system probe
        if ( !$no_system ) {
            my $probe   = $self->_make_probe($abi);
            my $receipt = $probe->probe( $spec, kind => $kind );
            if ( defined $receipt ) {
                return {
                    name      => $receipt->name,
                    version   => $receipt->version,
                    kind      => $receipt->kind,
                    source    => 'system',
                    provider  => $receipt->provider,
                    installed => true,
                    receipt   => $receipt->to_hash,
                    abi       => $abi->to_hash
                };
            }
        }

        # Fallback providers
        if ( !defined $prov && @$fallback_providers ) {
            for my $fp (@$fallback_providers) {
                my $cfp = $self->_canonical_provider($fp);
                my $p   = eval { $self->get_provider($fp) };
                next
                    unless defined $p &&
                    $p->supports_os( $abi->os ) &&
                    ( exists $providers_map->{$fp} || exists $providers_map->{$cfp} || $p->available );
                next if $p->is_system_mutating;
                next if $abi->is_cross($host_abi) && !$p->supports_cross;
                if ( my $r = eval { $p->info( $spec, abi => $abi, %opts ) } ) {
                    return {
                        name      => $r->name,
                        version   => $r->version,
                        kind      => $r->kind,
                        source    => $r->source,
                        provider  => $cfp // $fp,
                        installed => false,
                        receipt   => $r->to_hash,
                        abi       => $abi->to_hash
                    };
                }
            }
        }
        die "Package '" . $spec->to_string . "' not found (checked xenofiles, store, system, and providers)\n";
    }

    method search ( $queries, %opts ) {
        my @qlist = ref($queries) eq 'ARRAY' ? $queries->@* : ($queries);
        @qlist = ('*') unless @qlist;
        my @groups;
        for my $raw_q (@qlist) {
            if ( $raw_q =~ /\A([A-Za-z_][A-Za-z0-9_-]*)::(.+)\z/ ) {
                my ( $pid, $sub_q ) = ( lc($1), $2 );
                if ( $pid eq 'xeno' ) {
                    my $res = eval { [ $self->repo->search_details($sub_q) ] };
                    my @r   = ( defined $res && ref($res) eq 'ARRAY' ) ? @$res : ();
                    push @groups, { query => $raw_q, results => \@r };
                    next;
                }
                my $p = $self->get_provider($pid);
                die "Provider '$pid' is not available on this host\n" unless $p->available;
                my $res = eval { [ $p->search( $sub_q, %opts ) ] };
                my @r   = ( defined $res && ref($res) eq 'ARRAY' ) ? @$res : ();
                push @groups, { query => $raw_q, results => \@r };
                next;
            }
            my @hits;
            if ( my $rp = $self->repo ) {
                my $res = eval { [ $rp->search_details($raw_q) ] };
                @hits = @$res if defined $res && ref($res) eq 'ARRAY';
            }
            if ( ( $opts{all} || !@hits ) && @$fallback_providers ) {
                for my $pid (@$fallback_providers) {
                    next if $pid eq 'xeno';
                    my $p = eval { $self->get_provider($pid) };
                    next unless defined $p && $p->available;
                    my $res = eval { [ $p->search( $raw_q, %opts ) ] };
                    push @hits, @$res if defined $res && ref($res) eq 'ARRAY';
                }
            }
            push @groups, { query => $raw_q, results => \@hits };
        }
        return @groups;
    }

    method _resolve_single_node ( $req, $warnings, $pinned_versions = {}, $decisions = undef ) {
        my $name       = $req->{name};
        my $role       = $req->{role};
        my $abi        = $req->{abi};
        my $prov       = $req->{provider};
        my $canon_prov = $self->_canonical_provider($prov);
        my $con        = $req->{constraint};
        my $exp_opts   = $req->{explicit_options};
        my $kind       = $role eq 'tool' ? 'binary' : 'library';
        my $merged_spec
            = Xeno::Spec->new( provider => $prov, name => $name, version => $con, options => $exp_opts, components => $req->{components} // [] );

        if ( defined $canon_prov && $SYSTEM_MUTATING_PROVS{$canon_prov} ) {
            die "System package manager '${prov}::' cannot be used for cross-target '$abi'\n" if $abi->is_cross($host_abi);
            return $provider_resolver->( $merged_spec, $abi, $role )                          if defined $provider_resolver;
            my $injected = exists $providers_map->{$prov} || exists $providers_map->{$canon_prov};
            my $p        = $self->get_provider($prov);
            if ( !$injected ) {
                die "Provider '${prov}::' is not supported on OS '" . $abi->os . "'\n" unless $p->supports_os( $abi->os );
                die "Provider '${prov}::' is not available on this host\n"             unless $p->available;
            }
            return {
                key           => $req->{key},
                name          => $name,
                role          => $role,
                abi           => $abi,
                abi_key       => $abi->abi_key($kind),
                kind          => $kind,
                provider      => $prov,
                action        => 'provider_install',
                spec          => $merged_spec,
                version       => defined($con) ? $con->raw : undef,
                options       => { $exp_opts->%* },
                requires      => [],
                requires_tool => [],
                recommends    => [],
                conflicts     => [],
                sources       => [],
                digest        => undef
            };
        }
        if ( defined $canon_prov && $PROBE_PROVS{$canon_prov} ) {
            my $probe   = $self->_make_probe($abi);
            my $receipt = $probe->probe( $merged_spec, kind => $kind, allow_unverified_options => true );
            if ( defined $receipt ) {
                return {
                    key           => $req->{key},
                    name          => $name,
                    role          => $role,
                    abi           => $abi,
                    abi_key       => $receipt->abi_key,
                    kind          => $receipt->kind,
                    provider      => $receipt->provider,
                    action        => 'reuse_system',
                    receipt       => $receipt,
                    spec          => $merged_spec,
                    version       => $receipt->version,
                    options       => $receipt->options,
                    requires      => [],
                    requires_tool => [],
                    recommends    => [],
                    conflicts     => [],
                    sources       => [],
                    digest        => $receipt->digest
                };
            }
            if ( $canon_prov eq 'alien' ) {
                return $provider_resolver->( $merged_spec, $abi, $role ) if defined $provider_resolver;
                my $ap = eval { $self->get_provider('alien') };
                if ( defined($ap) && !$abi->is_cross($host_abi) && defined( $ap->cpanm_bin ) ) {
                    return {
                        key           => $req->{key},
                        name          => $name,
                        role          => $role,
                        abi           => $abi,
                        abi_key       => $abi->abi_key($kind),
                        kind          => $kind,
                        provider      => 'alien',
                        action        => 'provider_install',
                        spec          => $merged_spec,
                        version       => defined($con) ? $con->raw : undef,
                        options       => { $exp_opts->%* },
                        requires      => [],
                        requires_tool => [],
                        recommends    => [],
                        conflicts     => [],
                        sources       => [],
                        digest        => undef
                    };
                }
            }
            die "Provider '${prov}::' could not locate compatible '$merged_spec' for ABI '$abi'\n";
        }
        if ( defined $canon_prov && $EXTERNAL_PROVS{$canon_prov} ) {
            return $provider_resolver->( $merged_spec, $abi, $role ) if defined $provider_resolver;
            if ( my $stored = $self->_find_store_match( $name, $abi, $con, $exp_opts, $canon_prov ) ) {
                return {
                    key           => $req->{key},
                    name          => $name,
                    role          => $role,
                    abi           => $abi,
                    abi_key       => $stored->abi_key,
                    kind          => $stored->kind,
                    provider      => $stored->provider,
                    action        => 'reuse_store',
                    receipt       => $stored,
                    spec          => $merged_spec,
                    version       => $stored->version,
                    options       => $stored->options,
                    requires      => [],
                    requires_tool => [],
                    recommends    => [],
                    conflicts     => [],
                    sources       => [],
                    digest        => $stored->digest
                };
            }
            my $injected = exists $providers_map->{$prov} || exists $providers_map->{$canon_prov};
            my $p        = $self->get_provider($prov);
            my @auto_tools;
            if ( !$injected ) {
                die "Provider '${prov}::' is not supported on OS '" . $abi->os . "'\n" unless $p->supports_os( $abi->os );
                if ( !$p->available ) {
                    my $tool_name = $PROVIDER_TOOL{$prov} // $PROVIDER_TOOL{$canon_prov};
                    if ( defined($tool_name) && $self->_can_bootstrap_tool($tool_name) ) {
                        push @auto_tools, Xeno::Spec->new( name => $tool_name );
                    }
                    else {
                        die "Provider '${prov}::' is not available on this host\n";
                    }
                }
                if ( ( $canon_prov eq 'conan' || $canon_prov eq 'vcpkg' ) && !defined( $self->capabilities->cmake_bin ) ) {
                    if ( $self->_can_bootstrap_tool('cmake') ) {
                        push @auto_tools, Xeno::Spec->new( name => 'cmake' );
                    }
                }
            }
            die "Provider '${prov}::' does not support cross-target '$abi'\n" if $abi->is_cross($host_abi) && !$p->supports_cross;
            return {
                key           => $req->{key},
                name          => $name,
                role          => $role,
                abi           => $abi,
                abi_key       => $abi->abi_key($kind),
                kind          => $kind,
                provider      => $prov,
                action        => 'provider_install',
                spec          => $merged_spec,
                version       => defined($con) ? $con->raw : undef,
                options       => { $exp_opts->%* },
                requires      => [],
                requires_tool => \@auto_tools,
                recommends    => [],
                conflicts     => [],
                sources       => [],
                digest        => undef
            };
        }
        die "Unknown package provider '$prov'\n" if defined $canon_prov && $canon_prov ne 'dist' && $canon_prov ne 'xeno';
        my $xenofile_path = $self->_find_xenofile( $name, $prov );
        my $xenofile      = defined $xenofile_path ? Xeno::Recipe->load_file($xenofile_path) : undef;
        die "No ${prov} xenofile found for '$name'\n" if defined $prov && ( $prov eq 'dist' || $prov eq 'xeno' ) && !defined $xenofile;
        if ( defined $xenofile ) {
            my ( $coerced_probe, $exp_probe ) = eval { $xenofile->coerce_options( $exp_opts, $abi, $host_abi ) };
            my $probe_ctx = $coerced_probe ?
                Xeno::Recipe::Context->new(
                xenofile         => $xenofile,
                abi              => $abi,
                host_abi         => $host_abi,
                options          => $coerced_probe,
                explicit_options => $exp_probe
                ) :
                undef;
            my @cands = $xenofile->matching_versions( $con, $probe_ctx );
            @cands = ('0.0.0') if !@cands && !$xenofile->available_versions && !defined($con);
            die "No matching version found in xenofile '$name'" . ( defined($con) ? " for constraint '$con'" : '' ) . "\n" unless @cands;
            my $chosen_ver;
            if ( defined( my $pin_v = $pinned_versions->{ $req->{key} } ) ) {
                if ( defined($con) && !$con->satisfies($pin_v) ) {
                    die "Version conflict for '$name': pinned '$pin_v' does not satisfy '$con'\n";
                }
                $chosen_ver = $pin_v;
            }
            else {
                $chosen_ver = $cands[0];
                if ( defined $decisions && @cands > 1 && !$decisions->{seen}{ $req->{key} }++ ) {
                    push $decisions->{list}->@*, { key => $req->{key}, name => $name, chosen => $chosen_ver, candidates => \@cands };
                }
            }
            try {
                my $eval  = $self->_evaluate_xenofile_auto( $xenofile, $abi, $chosen_ver, $con, $exp_opts );
                my $rkind = $role eq 'tool' ? ( $xenofile->kind eq 'toolchain' ? 'toolchain' : 'binary' ) : $xenofile->kind;
                if ( !$no_system &&
                    !req_is_explicit_xenofile($req) &&
                    !( $force_roots && $req->{is_root} ) &&
                    !defined( $self->_find_store_match( $name, $abi, $con, $exp_opts ) ) ) {
                    my $probe   = $self->_make_probe($abi);
                    my $receipt = $probe->probe( $merged_spec, kind => $rkind )
                        // $self->_probe_readonly_extsources( $xenofile, $abi, $merged_spec, $eval->{options} )
                        // $self->_probe_xenofile_fetch_hook( $xenofile, $abi, $merged_spec, $eval->{options}, $rkind );
                    if ( defined $receipt ) {
                        return {
                            key           => $req->{key},
                            name          => $name,
                            role          => $role,
                            abi           => $abi,
                            abi_key       => $receipt->abi_key,
                            kind          => $receipt->kind,
                            provider      => $receipt->provider,
                            action        => 'reuse_system',
                            receipt       => $receipt,
                            spec          => $merged_spec,
                            version       => $receipt->version,
                            options       => $receipt->options,
                            requires      => [],
                            requires_tool => [],
                            recommends    => [],
                            conflicts     => [],
                            sources       => [],
                            digest        => $receipt->digest
                        };
                    }
                }
                return {
                    key                => $req->{key},
                    name               => $name,
                    role               => $role,
                    abi                => $abi,
                    abi_key            => $abi->abi_key($rkind),
                    kind               => $rkind,
                    provider           => ( $prov // 'xeno' ),
                    action             => 'xeno_pending',
                    xenofile           => $xenofile,
                    xeno_hash          => $eval->{xeno_hash} // $xenofile->xeno_hash,
                    evaluation         => $eval,
                    spec               => $merged_spec,
                    version            => $eval->{version},
                    options            => $eval->{options},
                    explicit_options   => $eval->{explicit_options},
                    requires           => $eval->{requires},
                    requires_tool      => $eval->{requires_tool},
                    recommends         => $eval->{recommends},
                    conflicts          => $eval->{conflicts},
                    private_deps       => $eval->{private_deps}       // {},
                    extsources         => $eval->{extsources}         // [],
                    patches            => $eval->{patches}            // [],
                    policies           => $eval->{policies}           // {},
                    components         => $eval->{components}         // {},
                    default_components => $eval->{default_components} // [],
                    sources            => $eval->{sources},
                    digest             => undef
                };
            }
            catch ($e) {
                die "Failed evaluating xenofile '$name' for '$abi': $e";
            };
        }
        if ( my $stored = $self->_find_store_match( $name, $abi, $con, $exp_opts ) ) {
            return {
                key           => $req->{key},
                name          => $name,
                role          => $role,
                abi           => $abi,
                abi_key       => $stored->abi_key,
                kind          => $stored->kind,
                provider      => $stored->provider,
                action        => 'reuse_store',
                receipt       => $stored,
                spec          => $merged_spec,
                version       => $stored->version,
                options       => $stored->options,
                requires      => [],
                requires_tool => [],
                recommends    => [],
                conflicts     => [],
                sources       => [],
                digest        => $stored->digest
            };
        }
        if ( !$no_system ) {
            my $probe   = $self->_make_probe($abi);
            my $receipt = $probe->probe( $merged_spec, kind => $kind );
            if ( defined $receipt ) {
                return {
                    key           => $req->{key},
                    name          => $name,
                    role          => $role,
                    abi           => $abi,
                    abi_key       => $receipt->abi_key,
                    kind          => $receipt->kind,
                    provider      => $receipt->provider,
                    action        => 'reuse_system',
                    receipt       => $receipt,
                    spec          => $merged_spec,
                    version       => $receipt->version,
                    options       => $receipt->options,
                    requires      => [],
                    requires_tool => [],
                    recommends    => [],
                    conflicts     => [],
                    sources       => [],
                    digest        => $receipt->digest
                };
            }
        }
        if ( !defined $prov && @$fallback_providers ) {
            for my $fp (@$fallback_providers) {
                my $cand = $self->_try_provider_node( $fp, $name, $role, $abi, $con, $exp_opts, $req->{key}, $kind, {}, false );
                return $cand if defined $cand;
            }
        }
        if ( !defined $prov && $role eq 'tool' ) {
            my $boot = $self->_resolve_tool_bootstrap($req);
            return $boot if defined $boot;
        }
        if ( !defined $prov && @$fallback_providers ) {
            for my $fp (@$fallback_providers) {
                next if defined($name) && defined($fp) && $role eq 'tool' && $fp eq $name;
                my $cand = $self->_try_provider_node( $fp, $name, $role, $abi, $con, $exp_opts, $req->{key}, $kind, {}, false );
                return $cand if defined $cand;
            }
        }
        die "Could not resolve '$merged_spec' for ABI '$abi' (not in store, system, or xenofiles)\n";
    }

    method _merge_request ( $reqs, $spec, $role, $abi, $is_root = false ) {
        my $name    = $spec->name;
        my $key     = node_key( $name, $role, $abi );
        my $changed = false;
        if ( !exists $reqs->{$key} ) {
            $reqs->{$key} = {
                key              => $key,
                name             => $name,
                role             => $role,
                abi              => $abi,
                provider         => $spec->provider,
                constraint       => $spec->version,
                explicit_options => $spec->options,
                components       => [ $spec->components ],
                is_root          => ( $is_root ? true : false ),
                dirty            => true
            };
            return ( $key, true );
        }
        my $cur = $reqs->{$key};
        $cur->{is_root} = true if $is_root;
        if ( $spec->has_components ) {
            my %have = map { $_ => true } ( $cur->{components} // [] )->@*;
            for my $c ( $spec->components ) {
                next if $have{$c}++;
                push $cur->{components}->@*, $c;
                $changed = true;
            }
        }
        if ( defined $spec->provider ) {
            if ( !defined $cur->{provider} ) {
                $cur->{provider} = $spec->provider;
                $changed = true;
            }
            elsif ( $cur->{provider} ne $spec->provider ) {
                die "Provider conflict for '$name': '$cur->{provider}' vs '" . $spec->provider . "'\n";
            }
        }
        if ( defined $spec->version ) {
            if ( !defined $cur->{constraint} ) {
                die "Version conflict for '$name': unsatisfiable constraint '" . $spec->version->raw . "'\n" unless $spec->version->is_satisfiable;
                $cur->{constraint} = $spec->version;
                $changed = true;
            }
            else {
                my $old_con = $cur->{constraint};
                my $merged  = eval { $old_con->and( $spec->version ) };
                die "Version conflict for '$name': $@" if $@;
                die "Version conflict for '$name': incompatible constraints '$old_con' and '" . $spec->version->raw . "'\n"
                    unless $merged->is_satisfiable;
                if ( !$old_con->equals($merged) ) {
                    $cur->{constraint} = $merged;
                    $changed = true;
                }
            }
        }
        my $new_opts = $spec->options;
        for my ( $k, $v )( $new_opts->%* ) {
            if ( exists $cur->{explicit_options}{$k} ) {
                my $existing = $cur->{explicit_options}{$k};
                if ( !values_equal( $existing, $v ) ) {
                    die "Option conflict for '$name': option '$k' requested as both '$existing' and '$v'\n";
                }
            }
            else {
                $cur->{explicit_options}{$k} = $v;
                $changed = true;
            }
        }
        $cur->{dirty} = true if $changed;
        return ( $key, $changed );
    }

    method _solve_plan ( $root_specs, $pinned_versions, $budget_ref ) {
        my %reqs;
        my %nodes;
        my @root_keys;
        my @warnings;
        my %disabled_optional;
        my %requested_by;
        my $decisions = { seen => {}, list => [] };
        my $failing_key;
        my $ok = eval {
            for my $rs (@$root_specs) {
                my ($rk) = $self->_merge_request( \%reqs, $rs, 'target', $target_abi, true );
                push @root_keys, $rk;
            }
            my $max_passes = 64;
            my $pass       = 0;
            while ( ++$pass <= $max_passes ) {
                my $any_dirty   = false;
                my $need_repass = false;
                for my $key ( sort keys %reqs ) {
                    next unless $reqs{$key}{dirty};
                    $any_dirty         = true;
                    $reqs{$key}{dirty} = false;
                    $failing_key       = $key;
                    $nodes{$key}       = $self->_resolve_single_node( $reqs{$key}, \@warnings, $pinned_versions, $decisions );
                    $failing_key       = undef;
                }
                my ( %visited, %on_stack );
                my @stack_frames;
                my $restart_walk = false;
                my $walk;
                $walk = sub ($k) {
                    return if $visited{$k} || $restart_walk;
                    my $node = $nodes{$k} // return;
                    $on_stack{$k} = $#stack_frames;
                    my @edges = (
                        ( map { { spec => $_, role => 'target', optional => false } } $node->{requires}->@* ),
                        ( map { { spec => $_, role => 'tool',   optional => false } } $node->{requires_tool}->@* ),
                        ( map { { spec => $_, role => 'target', optional => true } } $node->{recommends}->@* )
                    );
                    my @resolved_edges;
                    for my $edge (@edges) {
                        my $cspec   = $edge->{spec};
                        my $crole   = $edge->{role};
                        my $cabi    = $crole eq 'tool' ? $host_abi : $target_abi;
                        my $ckey    = node_key( $cspec->name, $crole, $cabi );
                        my $edge_id = "$k->$ckey";
                        next if $disabled_optional{$edge_id};
                        $requested_by{$ckey}{$k} = true;
                        if ( exists $on_stack{$ckey} ) {
                            if ( $edge->{optional} ) {
                                $disabled_optional{$edge_id} = true;
                                push @warnings, "Broke optional cycle on '$node->{name}' -> '" . $cspec->name . "'";
                                next;
                            }
                            my $cycle_start = $on_stack{$ckey};
                            my $broke       = false;
                            for ( my $idx = $#stack_frames; $idx > $cycle_start; $idx-- ) {
                                my $fr = $stack_frames[$idx];
                                if ( $fr->{incoming_optional} ) {
                                    $disabled_optional{ $fr->{incoming_edge_id} } = true;
                                    push @warnings, "Broke optional cycle on '$fr->{parent_name}' -> '$fr->{name}'";
                                    $broke        = true;
                                    $restart_walk = true;
                                    last;
                                }
                            }
                            return if $restart_walk;
                            if ( !$broke ) {
                                my @names = map { $_->{name} } @stack_frames[ $cycle_start .. $#stack_frames ];
                                my $trace = join ' -> ', @names, $cspec->name;
                                $failing_key = $ckey;
                                die "Dependency cycle detected: $trace\n";
                            }
                        }
                        if ( $edge->{optional} ) {
                            my $eok = eval {
                                my ( $added_k, $changed ) = $self->_merge_request( \%reqs, $cspec, $crole, $cabi );
                                if ( $reqs{$added_k}{dirty} ) {
                                    my $had_node = exists $nodes{$added_k};
                                    $reqs{$added_k}{dirty} = false;
                                    $nodes{$added_k}       = $self->_resolve_single_node( $reqs{$added_k}, \@warnings, $pinned_versions, $decisions );
                                    $need_repass           = true if $had_node && $changed;
                                }
                                1;
                            };
                            if ( !$eok ) {
                                $disabled_optional{$edge_id} = true;
                                push @warnings, "Skipping optional dependency '$cspec' for '$node->{name}': $@";
                                next;
                            }
                        }
                        elsif ( $crole eq 'tool' && ( $node->{action} // '' ) eq 'xeno_pending' ) {
                            my $tok = eval {
                                my ( $added_k, $changed ) = $self->_merge_request( \%reqs, $cspec, $crole, $cabi );
                                if ( $reqs{$added_k}{dirty} ) {
                                    my $had_node = exists $nodes{$added_k};
                                    $reqs{$added_k}{dirty} = false;
                                    $nodes{$added_k}       = $self->_resolve_single_node( $reqs{$added_k}, \@warnings, $pinned_versions, $decisions );
                                    $need_repass           = true if $had_node && $changed;
                                }
                                1;
                            };
                            if ( !$tok ) {
                                $node->{tool_errors}{$ckey} = $@;
                                push @warnings, "Tool '$cspec' unavailable for '$node->{name}': $@";
                                next;
                            }
                        }
                        else {
                            $failing_key = $ckey;
                            my ( $added_k, $changed ) = $self->_merge_request( \%reqs, $cspec, $crole, $cabi );
                            if ( $reqs{$added_k}{dirty} ) {
                                my $had_node = exists $nodes{$added_k};
                                $reqs{$added_k}{dirty} = false;
                                $nodes{$added_k}       = $self->_resolve_single_node( $reqs{$added_k}, \@warnings, $pinned_versions, $decisions );
                                $need_repass           = true if $had_node && $changed;
                            }
                            $failing_key = undef;
                        }
                        my $is_priv = ( $crole eq 'target' && ( $node->{private_deps}{ $cspec->name } // false ) ) ? true : false;
                        push @resolved_edges, { key => $ckey, role => $crole, optional => $edge->{optional}, private => $is_priv };
                        push @stack_frames,
                            {
                            key               => $ckey,
                            name              => $cspec->name,
                            parent_name       => $node->{name},
                            incoming_edge_id  => $edge_id,
                            incoming_optional => $edge->{optional}
                            };
                        $walk->($ckey);
                        pop @stack_frames;
                        return if $restart_walk;
                    }
                    $node->{edges} = \@resolved_edges;
                    delete $on_stack{$k};
                    $visited{$k} = true;
                };
                for my $rk (@root_keys) {
                    push @stack_frames,
                        { key => $rk, name => $nodes{$rk}{name}, parent_name => undef, incoming_edge_id => undef, incoming_optional => false };
                    $walk->($rk);
                    pop @stack_frames;
                    last if $restart_walk;
                }
                last unless $restart_walk || $need_repass || $any_dirty || grep { $_->{dirty} } values %reqs;
            }
            die "Resolver exceeded $max_passes convergence passes\n" if $pass > $max_passes;
            my ( %reachable, @rq );
            @rq = @root_keys;
            while ( my $rk = shift @rq ) {
                next if $reachable{$rk}++;
                push @rq, map { $_->{key} } ( $nodes{$rk}{edges} // [] )->@*;
            }
            for my $k ( sort keys %reachable ) {
                my $node = $nodes{$k};
                for my $cspec ( $node->{conflicts}->@* ) {
                    for my $ok ( sort keys %reachable ) {
                        next if $ok eq $k;
                        my $other = $nodes{$ok};
                        next unless $other->{name} eq $cspec->name;
                        next if $other->{role} eq 'tool' && $node->{role} eq 'target';
                        if ( !defined( $other->{version} ) || $cspec->matches_version( $other->{version} ) ) {
                            $failing_key = $k;
                            die "Conflict: '$node->{name}' forbids '$other->{name}' ($cspec)\n";
                        }
                    }
                }
            }
            1;
        };
        if ( !$ok ) {
            my $err = $@;
            if ( $$budget_ref > 0 && $decisions->{list}->@* ) {
                my @ordered_decisions;
                my %seen_d;
                if ( defined $failing_key ) {
                    for my $d ( reverse $decisions->{list}->@* ) {
                        if ( $d->{key} eq $failing_key || $requested_by{$failing_key}{ $d->{key} } ) {
                            push @ordered_decisions, $d unless $seen_d{ $d->{key} }++;
                        }
                    }
                }
                for my $d ( reverse $decisions->{list}->@* ) {
                    push @ordered_decisions, $d unless $seen_d{ $d->{key} }++;
                }
                for my $d (@ordered_decisions) {
                    my @alts;
                    my $past = false;
                    for my $c ( $d->{candidates}->@* ) {
                        if ($past) {
                            push @alts, $c;
                        }
                        elsif ( $c eq $d->{chosen} ) {
                            $past = true;
                        }
                    }
                    for my $alt (@alts) {
                        last if $$budget_ref <= 0;
                        $$budget_ref--;
                        my $next_pins = { %$pinned_versions, $d->{key} => $alt };
                        my @res       = eval { $self->_solve_plan( $root_specs, $next_pins, $budget_ref ) };
                        return @res if !$@ && @res;
                    }
                }
            }
            die $err;
        }
        return ( \%reqs, \%nodes, \@root_keys, \@warnings );
    }

    method plan (@raw_specs) {
        die "plan() requires at least one package spec\n" unless @raw_specs;
        my @root_specs = map { $_ isa Xeno::Spec ? $_ : Xeno::Spec->parse($_) } @raw_specs;
        my $budget     = 64;
        my ( $reqs_ref, $nodes_ref, $root_keys_ref, $warnings_ref ) = $self->_solve_plan( \@root_specs, {}, \$budget );
        my %reqs      = $reqs_ref->%*;
        my %nodes     = $nodes_ref->%*;
        my @root_keys = $root_keys_ref->@*;
        my @warnings  = $warnings_ref->@*;
        my ( %topo_seen, @order );
        my $topo_visit;
        $topo_visit = sub ($k) {
            return if $topo_seen{$k}++;
            my $node = $nodes{$k} // return;
            for my $edge ( ( $node->{edges} // [] )->@* ) {
                $topo_visit->( $edge->{key} );
            }
            push @order, $k;
        };
        $topo_visit->($_) for @root_keys;
        %nodes = map { $_ => $nodes{$_} } @order;
        for my $k (@order) {
            my $node = $nodes{$k};
            next unless $node->{action} eq 'xeno_pending';
            my @dep_digests = grep { defined $_ && $_ ne '' } map {
                my $ek = $_->{key};
                $_->{role} eq 'target' ? ( $nodes{$ek}{digest} ) : ();
            } ( $node->{edges} // [] )->@*;
            my $dig = $store->compute_digest(
                name         => $node->{name},
                version      => $node->{version},
                kind         => $node->{kind},
                xeno_hash    => $node->{xeno_hash},
                abi          => $node->{abi},
                options      => $node->{options},
                dependencies => \@dep_digests
            );
            $node->{digest}      = $dig;
            $node->{dep_digests} = \@dep_digests;
            my $slot = $store->slot_dir( name => $node->{name}, version => $node->{version}, abi_key => $node->{abi_key}, digest => $dig );
            $node->{slot} = $slot;
            if ( $store->has_slot($slot) ) {
                $node->{action}  = 'reuse_store';
                $node->{receipt} = $store->load_receipt($slot);
            }
            elsif ( !$no_system && !req_is_explicit_xenofile( $reqs{$k} ) && !( $force_roots && $reqs{$k}{is_root} ) ) {
                my $probe   = $self->_make_probe( $node->{abi} );
                my $receipt = $probe->probe( $node->{spec}, kind => $node->{kind} )
                    // $self->_probe_readonly_extsources( $node->{xenofile}, $node->{abi}, $node->{spec}, $node->{options} )
                    // $self->_probe_xenofile_fetch_hook( $node->{xenofile}, $node->{abi}, $node->{spec}, $node->{options}, $node->{kind} );
                if ( defined $receipt ) {
                    $node->{action}  = 'reuse_system';
                    $node->{receipt} = $receipt;
                    $node->{version} = $receipt->version;
                }
                else {
                    $node->{action} = 'build';
                }
            }
            else {
                $node->{action} = 'build';
            }
        }

        # Reused store/system nodes do not need build-time tool dependencies
        if ($prune_reused_tools) {
            for my $k (@order) {
                my $node = $nodes{$k};
                if ( $node->{action} eq 'reuse_store' || $node->{action} eq 'reuse_system' ) {
                    $node->{edges} = [ grep { $_->{role} ne 'tool' } ( $node->{edges} // [] )->@* ];
                }
            }
        }
        my $caps          = $preflight ? $self->capabilities : undef;
        my $fallback_used = false;
        for my $k (@order) {
            my $node = $nodes{$k};
            next unless $node->{action} eq 'build';
            my $eval       = $node->{evaluation} // {};
            my $xenofile   = $node->{xenofile};
            my $first_src  = ( $node->{sources} // [] )->[0];
            my $eff_driver = ( ref($first_src) eq 'HASH' && defined $first_src->{driver} && $first_src->{driver} ne '' ) ? $first_src->{driver} :
                ( $eval->{driver} // ( defined($xenofile) ? $xenofile->driver : undef ) );
            if ( !defined($eff_driver) || $eff_driver eq '' ) {
                $eff_driver = ( $node->{kind} eq 'header_only' || $node->{kind} eq 'meta' ) ? 'header_only' : 'custom';
            }
            my $tool_errs = $node->{tool_errors} // {};
            my $drv_check = { ok => true };
            if ($preflight) {
                my @avail_tools
                    = map { $nodes{ $_->{key} }{name} } grep { $_->{role} eq 'tool' && exists $nodes{ $_->{key} } } ( $node->{edges} // [] )->@*;
                $drv_check = $caps->can_run_driver( $eff_driver, kind => $node->{kind}, available_tools => \@avail_tools );
            }
            my $check_err;
            if ( defined($xenofile) && defined( $xenofile->check_hook ) ) {
                my @resolved_deps = grep {defined}
                    map { $nodes{ $_->{key} }{receipt} } grep { $_->{role} eq 'target' && exists $nodes{ $_->{key} } } ( $node->{edges} // [] )->@*;
                my @resolved_tools = grep {defined}
                    map { $nodes{ $_->{key} }{receipt} } grep { $_->{role} eq 'tool' && exists $nodes{ $_->{key} } } ( $node->{edges} // [] )->@*;
                my $chk_ctx = $eval->{context}->_with_probe_env(
                    ( defined($cmd_runner) ? ( cmd_runner => $cmd_runner ) : () ),
                    deps  => \@resolved_deps,
                    tools => \@resolved_tools
                );
                eval { $xenofile->check_hook->($chk_ctx); 1 } or $check_err = $@;
            }
            if ( defined $check_err ) {
                chomp $check_err;
                if ( my $fb = $self->_fallback_prebuilt_for_node( $node, \@warnings ) ) {
                    $nodes{$k} = $fb;
                    $fallback_used = true;
                    next;
                }
                die "Cannot build '$node->{name}' on host '$host_abi' (unsupported):\n  $check_err\n";
            }
            my $policy_err;
            my $policies = $node->{policies} // $eval->{policies} // {};
            if ( $policies->{'package.fetch_only'} ) {
                $policy_err = "Policy 'package.fetch_only' forbids source builds for '$node->{name}'\n";
            }
            if ( keys(%$tool_errs) || !$drv_check->{ok} || defined($policy_err) ) {
                if ( my $fb = $self->_fallback_prebuilt_for_node( $node, \@warnings ) ) {
                    $nodes{$k} = $fb;
                    $fallback_used = true;
                    next;
                }
                my @reasons;
                push @reasons, $policy_err        if defined $policy_err;
                push @reasons, values %$tool_errs if keys %$tool_errs;
                if ( !$drv_check->{ok} ) {
                    push @reasons, "Driver '$eff_driver' requires missing host capabilities: " . join( ', ', $drv_check->{missing}->@* );
                    push @reasons, $drv_check->{hints}->@*;
                }
                my $detail = join( "\n  ", map { my $s = $_; chomp $s; $s } @reasons );
                die "Cannot build '$node->{name}' on host '$host_abi':\n  $detail\n";
            }
        }
        if ($fallback_used) {
            ( %topo_seen, @order ) = ( (), () );
            $topo_visit->($_) for @root_keys;
            %nodes = map { $_ => $nodes{$_} } @order;
        }
        return {
            requests   => \@root_specs,
            roots      => \@root_keys,
            target_abi => $target_abi,
            host_abi   => $host_abi,
            nodes      => \%nodes,
            order      => \@order,
            link_order => [ reverse @order ],
            warnings   => \@warnings
        };
    }

    method plan_to_tree ($plan) {
        die "plan_to_tree() expects a resolver plan hashref\n" unless ref($plan) eq 'HASH' && ref( $plan->{nodes} ) eq 'HASH';
        my %nodes     = $plan->{nodes}->%*;
        my @root_keys = ( $plan->{roots} // [] )->@*;
        my %visited;
        my $build_node;
        $build_node = sub ($k) {
            my $n = $nodes{$k} // return undef;
            return { name => $n->{name}, version => $n->{version} // '', status => 'installed', deps => [] } if $visited{$k}++;
            my $status   = $n->{action} eq 'reuse_store'  ? 'installed' : $n->{action} eq 'reuse_system' ? 'system' : 'install';
            my $type     = $n->{action} eq 'reuse_system' ? 'system'    : 'local';
            my $xenofile = $n->{xenofile};
            my $lic      = defined($xenofile) ? $xenofile->license : undef;
            my @deps;
            for my $edge ( ( $n->{edges} // [] )->@* ) {
                my $sub = $build_node->( $edge->{key} );
                push @deps, $sub if defined $sub;
            }
            return {
                name        => $n->{name},
                version     => $n->{version} // 'latest',
                req_version => defined( $n->{spec} ) && $n->{spec}->has_version ? $n->{spec}->version_string : '*',
                source      => $n->{provider} // 'sandbox',
                type        => $type,
                status      => $status,
                license     => $lic // 'n/a',
                deps        => \@deps
            };
        };
        if ( @root_keys == 1 ) {
            return $build_node->( $root_keys[0] );
        }
        my @children;
        for my $rk (@root_keys) {
            my $t = $build_node->($rk);
            push @children, $t if defined $t;
        }
        return {
            name        => 'install-plan',
            version     => '',
            req_version => '*',
            source      => 'xeno',
            type        => 'local',
            status      => 'install',
            license     => '',
            deps        => \@children
        };
    }

    method _try_provider_node ( $fp, $pkg_name, $role, $abi, $con, $exp_opts, $req_key, $kind, $visited = {}, $allow_bootstrap = true ) {
        return undef if $fp eq 'xeno' || $fp eq 'dist';
        return undef if $visited->{$fp};
        my $is_offline = ( $ENV{XENO_OFFLINE} || ( defined($repo) && $repo->offline ) ) ? true : false;
        return undef if $is_offline && $fp eq 'github';
        my $cand_spec = Xeno::Spec->new( provider => $fp, name => $pkg_name, version => $con, options => $exp_opts );
        my $cfp       = $self->_canonical_provider($fp);
        my $injected  = exists $providers_map->{$fp} || exists $providers_map->{$cfp};
        my $p         = eval { $self->get_provider($fp) };
        return undef unless defined $p;

        if ( !$injected ) {
            return undef unless $p->supports_os( $abi->os );
        }
        return undef if $p->is_system_mutating;
        return undef if $abi->is_cross($host_abi) && !$p->supports_cross;
        my @auto_tools;
        if ( !$p->available ) {
            return undef if $injected || !$allow_bootstrap;
            my $tool_name = $PROVIDER_TOOL{$fp} // $PROVIDER_TOOL{$cfp} // return undef;
            return undef unless $auto_bootstrap_tools;
            local $visited->{$fp} = true;
            my $boot_req = {
                key              => node_key( $tool_name, 'tool', $host_abi ),
                name             => $tool_name,
                role             => 'tool',
                abi              => $host_abi,
                constraint       => undef,
                explicit_options => {}
            };
            my $boot = $self->_resolve_tool_bootstrap( $boot_req, $visited ) // return undef;
            push @auto_tools, $boot->{spec} // Xeno::Spec->new( name => $tool_name );
        }
        return $provider_resolver->( $cand_spec, $abi, $role ) if defined $provider_resolver;
        my $resolved_ver = defined($con) ? $con->raw : undef;
        if ( !@auto_tools ) {
            my $p_info = eval { $p->info( $cand_spec, abi => $abi ) };
            return undef unless defined $p_info;
            $resolved_ver = $p_info->version // $resolved_ver;
        }
        return {
            key           => $req_key,
            name          => $pkg_name,
            role          => $role,
            abi           => $abi,
            abi_key       => $abi->abi_key($kind),
            kind          => $kind,
            provider      => $fp,
            action        => 'provider_install',
            spec          => $cand_spec,
            version       => $resolved_ver,
            options       => { $exp_opts->%* },
            edges         => [],
            requires      => [],
            requires_tool => \@auto_tools,
            recommends    => [],
            conflicts     => [],
            sources       => [],
            digest        => undef
        };
    }

    method _can_bootstrap_tool ($tool_name) {
        return false unless $auto_bootstrap_tools;
        my $probe_req = {
            key              => node_key( $tool_name, 'tool', $host_abi ),
            name             => $tool_name,
            role             => 'tool',
            abi              => $host_abi,
            provider         => undef,
            constraint       => undef,
            explicit_options => {},
            components       => []
        };
        my $ok = eval { $self->_resolve_single_node( $probe_req, [] ); 1 };
        return $ok ? true : false;
    }

    method _resolve_tool_bootstrap ( $req, $visited = {} ) {
        return undef unless $auto_bootstrap_tools;
        my $cands      = $TOOL_BOOTSTRAP{ lc( $req->{name} ) } // return undef;
        my $kind       = $req->{role} eq 'tool'                                         ? 'binary' : 'library';
        my $is_offline = ( $ENV{XENO_OFFLINE} || ( defined($repo) && $repo->offline ) ) ? true     : false;
        for my $pair (@$cands) {
            my ( $fp, $mapped_name ) = @$pair;
            next if $is_offline && $fp eq 'github';
            my $node = $self->_try_provider_node( $fp, $mapped_name, $req->{role}, $req->{abi}, $req->{constraint}, $req->{explicit_options},
                $req->{key}, $kind, $visited );
            return $node if defined $node;
        }
        return undef;
    }

    method _fallback_prebuilt_for_node ( $node, $warnings ) {
        my $xenofile = $node->{xenofile};
        if ( defined $xenofile ) {
            for my $ext ( ( $node->{extsources} // [] )->@* ) {
                my $ep = $ext->provider // next;
                next if $PROBE_PROVS{$ep} || $SYSTEM_MUTATING_PROVS{$ep};
                my $con  = $ext->version // $node->{spec}->version;
                my $opts = { ( $node->{spec}->options )->%*, ( $ext->options )->%* };
                my $cand = $self->_try_provider_node( $ep, $ext->name, $node->{role}, $node->{abi}, $con, $opts, $node->{key}, $node->{kind} );
                if ( defined $cand ) {
                    push @$warnings, "Falling back to extsource '${ep}::" . $ext->name . "' for '$node->{name}'";
                    return $cand;
                }
            }
        }
        for my $fp (@$fallback_providers) {
            my $cand = $self->_try_provider_node(
                $fp, $node->{name}, $node->{role}, $node->{abi},
                $node->{spec}->version,
                $node->{spec}->options,
                $node->{key}, $node->{kind}, {}, false
            );
            if ( defined $cand ) {
                push @$warnings, "Falling back to provider '${fp}::$node->{name}' for '$node->{name}'";
                return $cand;
            }
        }
        return undef;
    }
};
#
1
