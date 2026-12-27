use v5.40;
use experimental qw[class builtin];
#
class Xeno v0.0.3 {
    use builtin qw[blessed weaken];
    use Exporter;
    use Xeno::ABI;
    use Xeno::Build;
    use Xeno::Lockfile;
    use Xeno::Meta;
    use Xeno::Provider;
    use Xeno::Receipt;
    use Xeno::Repo;
    use Xeno::Resolver;
    use Xeno::Spec;
    use Xeno::Store;
    #
    our @EXPORT_OK   = qw[install resolve receipt xs_args xs_args_from_meta mb_args mb_args_from_meta env activate_env ffi_libs];
    our %EXPORT_TAGS = ( dsl => \@EXPORT_OK );
    #
    field $store      : param : reader = undef;
    field $target_abi : param : reader = undef;
    field $host_abi   : param : reader = undef;
    field $no_system  : param : reader = undef;
    field $dist_dirs  : param : reader = undef;
    field $xeno_dirs  : param : reader = undef;
    field $repo_dir   : param : reader = undef;
    field $repo       : param = undef;
    field $probe_opts : param : reader = {};
    field $cmd_runner : param : reader = undef;
    #
    ADJUST {
        $host_abi   //= Xeno::ABI->host_abi;
        $target_abi //= $host_abi;
        $store      //= Xeno::Store->new;
        $no_system  //= ( $ENV{XENO_NO_SYSTEM} ? true : false );
    }
    #
    sub import ( $class, @args ) {
        my ( $pkg, $file, $line ) = caller(0);
        if ( !@args && $pkg eq 'main' && ( $file eq '-e' || $file eq '-' ) ) {
            @args = (':dsl');
        }
        return unless @args;
        $class->Exporter::export_to_level( 1, $class, @args );
    }

    sub export {
        require Exporter;
        goto &Exporter::export;
    }

    sub default ($class) {
        state $inst;
        return $inst //= $class->new;
    }

    method repo () {
        return $repo //= Xeno::Repo->new( ( defined $xeno_dirs ? ( local_dirs => $xeno_dirs ) : () ) );
    }

    sub _dispatch ( $class_or_self, @args ) {
        if ( blessed($class_or_self) && $class_or_self isa Xeno ) {
            return ( $class_or_self, @args );
        }
        if ( defined $class_or_self && !ref($class_or_self) && $class_or_self eq __PACKAGE__ ) {
            return ( __PACKAGE__->default, @args );
        }
        return ( __PACKAGE__->default, $class_or_self, @args );
    }

    sub perl_abi ( $class = __PACKAGE__, %ov ) {
        return Xeno::ABI->perl_abi(%ov);
    }

    sub _provider_registry () {
        return Xeno::Provider->registry;
    }

    sub providers ( $self_or_class, %opts ) {
        my ( $self, %rest ) = ( blessed($self_or_class) && $self_or_class isa Xeno ) ? ( $self_or_class, %opts ) : ( undef, %opts );
        my @all = _provider_registry();
        return @all if $rest{all};
        my $abi = $rest{abi} // ( defined $self ? $self->target_abi : Xeno::ABI->host_abi );
        return grep {
            my $oses = $_->{os};
            ( grep { $_ eq 'all' || $abi->is_plat($_) } @$oses ) ? true : false;
        } @all;
    }

    method _make_resolver (%ov) {
        my $abi                = $ov{abi} // $ov{target_abi} // $target_abi;
        my $effective_repo_dir = exists $ov{repo_dir} ? $ov{repo_dir} : $repo_dir;
        my $repo_obj = exists $ov{repo} ? $ov{repo} : ( defined($effective_repo_dir) && $effective_repo_dir eq '' ? undef : $repo // $self->repo );
        return Xeno::Resolver->new(
            store      => $store,
            target_abi => $abi,
            host_abi   => $ov{host_abi}  // $host_abi,
            no_system  => $ov{no_system} // $no_system,
            dist_dirs  => $ov{dist_dirs} // $dist_dirs,
            ( defined( $ov{dist_xeno_dirs} ) ? ( dist_xeno_dirs => $ov{dist_xeno_dirs} ) : () ),
            xeno_dirs          => $ov{xeno_dirs} // $xeno_dirs,
            repo_dir           => $effective_repo_dir,
            repo               => $repo_obj,
            probe_opts         => $ov{probe_opts}         // $probe_opts,
            fallback_providers => $ov{fallback_providers} // ['xrepo'],
            ( exists $ov{preflight} ? ( preflight => $ov{preflight} ) : defined( $ov{cmd_runner} // $cmd_runner ) ? ( preflight => false ) : () ),
            ( exists $ov{prune_reused_tools}            ? ( prune_reused_tools => $ov{prune_reused_tools} )            : () ),
            ( exists $ov{force_roots}                   ? ( force_roots        => $ov{force_roots} )                   : () ),
            ( defined( $ov{cmd_runner} // $cmd_runner ) ? ( cmd_runner         => ( $ov{cmd_runner} // $cmd_runner ) ) : () )
        );
    }

    method _make_builder (%ov) {
        my $res = $self->_make_resolver(%ov);
        my $weak_builder;
        my $builder = Xeno::Build->new(
            store              => $store,
            cmd_runner         => $ov{cmd_runner} // $cmd_runner,
            provider_installer => sub ( $node, $deps, $tools ) {
                my $p    = $node->{provider};
                my $inst = eval { $res->get_provider($p) };
                if ( my $err = $@ ) {
                    die "Provider '${p}::' installer is not available for '$node->{name}': $err";
                }
                my $env_href
                    = ( defined($weak_builder) && ( ( $deps && @$deps ) || ( $tools && @$tools ) ) ) ?
                    $weak_builder->build_environment( $node->{abi}, $deps // [], $tools // [] ) :
                    undef;
                local %ENV = $env_href->%* if defined $env_href;
                return $inst->install( $node->{spec}, abi => $node->{abi} );
            }
        );
        $weak_builder = $builder;
        weaken $weak_builder;
        return $builder;
    }

    method _split_specs_and_opts (@args) {
        my ( @specs, %opts );
        while (@args) {
            my $a = shift @args;
            if ( !ref($a) &&
                defined($a) &&
                $a
                =~ /\A(?:abi|target_abi|host_abi|target|plat|arch|linkage|sysroot|no_system|dist_dirs|xeno_dirs|repo_dir|pin_roots|with|without|opts|version|provider|components|msvc|external|static|rpath|os|locked|strict|lockfile|force|skip_test|base_env|dist_xeno_dirs)\z/
                && @args ) {
                $opts{$a} = shift @args;
            }
            elsif ( ref($a) eq 'HASH' ) {
                %opts = ( %opts, %$a );
            }
            elsif ( ref($a) eq 'ARRAY' ) {
                push @specs, @$a;
            }
            else {
                push @specs, $a;
            }
        }
        return ( \@specs, \%opts );
    }

    sub install ( $first, @rest ) {
        my ( $self,      @args ) = _dispatch( $first, @rest );
        my ( $raw_specs, $opts ) = $self->_split_specs_and_opts(@args);
        my @specs = map {
            my $sp = $_ isa Xeno::Spec ? $_ : Xeno::Spec->parse($_);
            ( $opts->{with} || $opts->{without} || $opts->{opts} || $opts->{version} || $opts->{provider} || $opts->{components} ) ?
                $sp->with_overrides( map { exists $opts->{$_} ? ( $_ => $opts->{$_} ) : () } qw[with without opts version provider components] ) :
                $sp;
        } @$raw_specs;
        die "install() requires at least one spec\n" unless @specs || $opts->{locked};
        my $resolver = $self->_make_resolver( %$opts, ( $opts->{force} ? ( force_roots => true ) : () ) );
        my $plan
            = $opts->{locked} ?
            Xeno::Lockfile->read_file( $opts->{lockfile} // 'xeno.lock' )
            ->to_plan( $resolver, strict => exists $opts->{strict} ? $opts->{strict} : true, target_abi => $resolver->target_abi ) :
            $resolver->plan(@specs);
        my $builder = $self->_make_builder(%$opts);
        my $built   = $builder->build_plan(
            $plan,
            pin_roots => exists $opts->{pin_roots} ? $opts->{pin_roots} : true,
            force     => $opts->{force}     // false,
            skip_test => $opts->{skip_test} // false
        );
        my @root_keys  = ( $plan->{roots}    // [] )->@*;
        my @root_specs = ( $plan->{requests} // [] )->@*;
        my @closures;

        if (@$raw_specs) {
            for my $i ( 0 .. $#$raw_specs ) {
                my $sp = $specs[$i];
                my $rk;
                if ( $opts->{locked} ) {
                    ($rk) = grep { ( $plan->{nodes}{$_}{name} // '' ) eq $sp->name } @root_keys;
                    $rk //= ( grep { $plan->{nodes}{$_}{role} eq 'target' && $plan->{nodes}{$_}{name} eq $sp->name } $plan->{order}->@* )[0];
                    die "Locked plan does not contain requested package '" . $sp->name . "'\n" unless defined $rk;
                }
                else {
                    $rk = $root_keys[$i];
                }
                my $root         = $built->{receipts}{$rk};
                my @dep_receipts = _collect_target_deps( $rk, $plan, $built->{receipts} );
                if ( $sp->has_components ) {
                    $root = $root->for_components( $sp->components );
                }
                elsif ( $root->has_components ) {
                    my @def_comp = ( $plan->{nodes}{$rk}{default_components} // [] )->@*;
                    $root = $root->for_components(@def_comp) if @def_comp;
                }
                my $combined = @dep_receipts ? $root->combine(@dep_receipts) : $root;
                push @closures, $combined;
            }
        }
        else {
            for my $i ( 0 .. $#root_keys ) {
                my $rk           = $root_keys[$i];
                my $root         = $built->{receipts}{$rk} // next;
                my $sp           = $root_specs[$i]         // $plan->{nodes}{$rk}{spec};
                my @dep_receipts = _collect_target_deps( $rk, $plan, $built->{receipts} );
                if ( defined($sp) && $sp->has_components ) {
                    $root = $root->for_components( $sp->components );
                }
                elsif ( $root->has_components ) {
                    my @def_comp = ( $plan->{nodes}{$rk}{default_components} // [] )->@*;
                    $root = $root->for_components(@def_comp) if @def_comp;
                }
                my $combined = @dep_receipts ? $root->combine(@dep_receipts) : $root;
                push @closures, $combined;
            }
        }
        return wantarray ? @closures : ( @closures > 1 ? $closures[0]->combine( @closures[ 1 .. $#closures ] ) : $closures[0] );
    }

    sub _collect_target_deps ( $root_key, $plan, $receipts ) {
        my ( %seen, @deps );
        $seen{$root_key} = true;
        my $root_node = $plan->{nodes}{$root_key};
        my $root_static
            = ( $root_node->{abi} && $root_node->{abi}->is_static ) || ( exists( $root_node->{options}{shared} ) && !$root_node->{options}{shared} );
        my @queue = grep { $_->{role} eq 'target' && ( $root_static || !$_->{private} ) } ( $root_node->{edges} // [] )->@*;
        while ( my $e = shift @queue ) {
            my $ek = $e->{key};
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
            my $dnode   = $plan->{nodes}{$ek};
            my $dstatic = ( $dnode->{abi} && $dnode->{abi}->is_static ) || ( exists( $dnode->{options}{shared} ) && !$dnode->{options}{shared} );
            push @queue, grep { $_->{role} eq 'target' && ( ( $root_static && $dstatic ) || !$_->{private} ) } ( $dnode->{edges} // [] )->@*;
        }
        return @deps;
    }

    sub resolve ( $first, @rest ) {
        my ( $self, @args ) = _dispatch( $first, @rest );
        return $self->install( @args, pin_roots => false );
    }

    sub receipt ( $first, @rest ) {
        my ( $self, @args ) = _dispatch( $first, @rest );
        return scalar $self->resolve(@args);
    }

    sub ensure ( $first, @rest ) {
        my ( $self, @args ) = _dispatch( $first, @rest );
        return $self->install(@args);
    }

    sub info ( $first, @rest ) {
        my ( $self, @args ) = _dispatch( $first, @rest );
        return scalar $self->receipt(@args);
    }

    sub test ( $first, @rest ) {
        my ( $self,      @args ) = _dispatch( $first, @rest );
        my ( $raw_specs, $opts ) = $self->_split_specs_and_opts(@args);
        die "test() requires at least one spec\n" unless @$raw_specs;
        my @specs = map {
            my $sp = $_ isa Xeno::Spec ? $_ : Xeno::Spec->parse($_);
            ( $opts->{with} || $opts->{without} || $opts->{opts} || $opts->{version} || $opts->{provider} || $opts->{components} ) ?
                $sp->with_overrides( map { exists $opts->{$_} ? ( $_ => $opts->{$_} ) : () } qw[with without opts version provider components] ) :
                $sp;
        } @$raw_specs;
        my $resolver = $self->_make_resolver( %$opts, prune_reused_tools => false, ( $opts->{force} ? ( force_roots => true ) : () ) );
        my $plan     = $resolver->plan(@specs);
        for my $key ( $plan->{order}->@* ) {
            my $node = $plan->{nodes}{$key};
            $node->{action} = 'build' if $node->{action} eq 'reuse_store' && defined $node->{xenofile};
        }
        my $builder = $self->_make_builder(%$opts);
        my $built   = $builder->build_plan(
            $plan,
            pin_roots   => exists $opts->{pin_roots} ? $opts->{pin_roots} : true,
            force       => true,
            skip_test   => $opts->{skip_test} // false,
            strict_test => true
        );
        my @receipts = map { $built->{receipts}{$_} } $plan->{roots}->@*;
        return wantarray ? @receipts : ( @receipts > 1 ? $receipts[0]->combine( @receipts[ 1 .. $#receipts ] ) : $receipts[0] );
    }

    sub cflags ( $first, @rest ) {
        my ( $self,  @args ) = _dispatch( $first, @rest );
        my ( $specs, $opts ) = $self->_split_specs_and_opts(@args);
        my $r = scalar $self->receipt( @$specs, %$opts );
        return $r->cflags_string(%$opts);
    }

    sub libs ( $first, @rest ) {
        my ( $self,  @args ) = _dispatch( $first, @rest );
        my ( $specs, $opts ) = $self->_split_specs_and_opts(@args);
        my $r = scalar $self->receipt( @$specs, %$opts );
        return $r->libs_string(%$opts);
    }

    sub ffi_libs ( $first, @rest ) {
        my ( $self,  @args ) = _dispatch( $first, @rest );
        my ( $specs, $opts ) = $self->_split_specs_and_opts(@args);
        my $r = scalar $self->receipt( @$specs, %$opts );
        return wantarray ? $r->ffi_libs : $r->primary_shared_lib;
    }

    sub env_for ( $first, @rest ) {
        my ( $self,  @args ) = _dispatch( $first, @rest );
        my ( $specs, $opts ) = $self->_split_specs_and_opts(@args);
        my $base = delete $opts->{base_env} // \%ENV;
        die "env_for() requires at least one spec\n" unless @$specs;
        my $combined = scalar $self->resolve( @$specs, %$opts );
        my $merged   = $combined->build_env( $base, %$opts );
        my %delta;
        for my $k ( sort keys $merged->%* ) {
            next if exists $base->{$k} && defined( $base->{$k} ) && defined( $merged->{$k} ) && $base->{$k} eq $merged->{$k};
            $delta{$k} = $merged->{$k};
        }
        return ( $combined, $merged, \%delta );
    }

    sub fetch_info ( $first, @rest ) {
        my ( $self,  @args ) = _dispatch( $first, @rest );
        my ( $specs, $opts ) = $self->_split_specs_and_opts(@args);
        my $r = scalar $self->receipt( @$specs, %$opts );
        return { includedirs => [ $r->include_dirs ], linkdirs => [ $r->lib_dirs ], links => [ $r->libs ], defines => [ $r->defines ] };
    }

    sub xs_args ( $first, @rest ) {
        my ( $self, @args )      = _dispatch( $first, @rest );
        my ( $raw_specs, $opts ) = $self->_split_specs_and_opts(@args);
        my $xs_abi    = $opts->{abi} // $opts->{target_abi} // __PACKAGE__->perl_abi;
        my $r         = scalar $self->resolve( @$raw_specs, %$opts, abi => $xs_abi );
        my %proj_opts = map { exists $opts->{$_} ? ( $_ => $opts->{$_} ) : () } qw[msvc external static rpath os];
        $proj_opts{msvc} //= ( $xs_abi->is_windows && !$xs_abi->is_mingw ) ? true : false;
        return $r->xs_args(%proj_opts);
    }
    my sub _split_optional_path_and_opts (@args) {
        return ( undef,    () ) unless @args;
        return ( undef,    map {%$_} @args ) if ref( $args[0] ) eq 'HASH';
        return ( $args[0], %{ $args[1] } )   if @args == 2 && ref( $args[1] ) eq 'HASH';
        if ( @args % 2 == 1 ) {
            my $path = shift @args;
            return ( $path, @args );
        }
        return ( undef, @args );
    }

    sub xs_args_from_meta ( $first = undef, @rest ) {
        my ( $self,      @args ) = defined($first) ? _dispatch( $first, @rest ) : ( __PACKAGE__->default, @rest );
        my ( $meta_path, %opts ) = _split_optional_path_and_opts(@args);
        $meta_path //= Xeno::Meta->find_meta('.') // die "No META.json or MYMETA.json found\n";
        my $meta      = Xeno::Meta->from_file($meta_path) // die "No 'x_xeno' section found in '$meta_path'\n";
        my $xs_abi    = $opts{abi} // $opts{target_abi} // __PACKAGE__->perl_abi;
        my $specs     = $meta->resolve_specs( $xs_abi, host_abi => $self->host_abi );
        my @all_specs = ( $specs->{requires}->@*, $specs->{requires_tool}->@* );
        return () unless @all_specs;
        my @dist_dirs  = ( $meta->base_dir, ( $opts{dist_dirs} ? $opts{dist_dirs}->@* : () ) );
        my @dist_rdirs = (
            ( defined( $specs->{xeno_dir} ) && $specs->{xeno_dir} ne '' ? ( $specs->{xeno_dir} )    : () ),
            ( $opts{dist_xeno_dirs}                                     ? $opts{dist_xeno_dirs}->@* : () )
        );
        my @rdirs = (
            ( defined( $specs->{xeno_dir} ) && $specs->{xeno_dir} ne '' ? ( $specs->{xeno_dir} ) : () ),
            ( $opts{xeno_dirs}                                          ? $opts{xeno_dirs}->@*   : () ),
            ( defined( $self->xeno_dirs )                               ? $self->xeno_dirs->@*   : () )
        );
        my %meta_ov
            = ( dist_dirs => \@dist_dirs, ( @dist_rdirs ? ( dist_xeno_dirs => \@dist_rdirs ) : () ), ( @rdirs ? ( xeno_dirs => \@rdirs ) : () ) );
        my @lib_specs = $specs->{requires}->@*;
        $self->resolve( $specs->{requires_tool}->@*, %opts, abi => $self->host_abi, \%meta_ov ) if $specs->{requires_tool}->@*;
        return () unless @lib_specs;
        return $self->xs_args( @lib_specs, %opts, abi => $xs_abi, \%meta_ov );
    }

    sub mb_args ( $first, @rest ) {
        my ( $self, @args )      = _dispatch( $first, @rest );
        my ( $raw_specs, $opts ) = $self->_split_specs_and_opts(@args);
        my $xs_abi    = $opts->{abi} // $opts->{target_abi} // __PACKAGE__->perl_abi;
        my $r         = scalar $self->resolve( @$raw_specs, %$opts, abi => $xs_abi );
        my %proj_opts = map { exists $opts->{$_} ? ( $_ => $opts->{$_} ) : () } qw[msvc external static rpath os];
        $proj_opts{msvc} //= ( $xs_abi->is_windows && !$xs_abi->is_mingw ) ? true : false;
        return $r->mb_args(%proj_opts);
    }

    sub mb_args_from_meta ( $first = undef, @rest ) {
        my ( $self,      @args ) = defined($first) ? _dispatch( $first, @rest ) : ( __PACKAGE__->default, @rest );
        my ( $meta_path, %opts ) = _split_optional_path_and_opts(@args);
        $meta_path //= Xeno::Meta->find_meta('.') // die "No META.json or MYMETA.json found\n";
        my $meta      = Xeno::Meta->from_file($meta_path) // die "No 'x_xeno' section found in '$meta_path'\n";
        my $xs_abi    = $opts{abi} // $opts{target_abi} // __PACKAGE__->perl_abi;
        my $specs     = $meta->resolve_specs( $xs_abi, host_abi => $self->host_abi );
        my @all_specs = ( $specs->{requires}->@*, $specs->{requires_tool}->@* );
        return () unless @all_specs;
        my @dist_dirs  = ( $meta->base_dir, ( $opts{dist_dirs} ? $opts{dist_dirs}->@* : () ) );
        my @dist_rdirs = (
            ( defined( $specs->{xeno_dir} ) && $specs->{xeno_dir} ne '' ? ( $specs->{xeno_dir} )    : () ),
            ( $opts{dist_xeno_dirs}                                     ? $opts{dist_xeno_dirs}->@* : () )
        );
        my @rdirs = (
            ( defined( $specs->{xeno_dir} ) && $specs->{xeno_dir} ne '' ? ( $specs->{xeno_dir} ) : () ),
            ( $opts{xeno_dirs}                                          ? $opts{xeno_dirs}->@*   : () ),
            ( defined( $self->xeno_dirs )                               ? $self->xeno_dirs->@*   : () )
        );
        my %meta_ov
            = ( dist_dirs => \@dist_dirs, ( @dist_rdirs ? ( dist_xeno_dirs => \@dist_rdirs ) : () ), ( @rdirs ? ( xeno_dirs => \@rdirs ) : () ) );
        my @lib_specs = $specs->{requires}->@*;
        $self->resolve( $specs->{requires_tool}->@*, %opts, abi => $self->host_abi, \%meta_ov ) if $specs->{requires_tool}->@*;
        return () unless @lib_specs;
        return $self->mb_args( @lib_specs, %opts, abi => $xs_abi, \%meta_ov );
    }

    sub env ( $first, @rest ) {
        my ( $self, @args ) = _dispatch( $first, @rest );
        my $r = scalar $self->receipt(@args);
        return $r->build_env( \%ENV );
    }

    sub activate_env ( $first, @rest ) {
        my ( $self, $target, %opts ) = _dispatch( $first, @rest );
        my $r      = $target isa Xeno::Receipt ? $target : scalar $self->receipt( $target, %opts );
        my $merged = $r->build_env( \%ENV, %opts );
        for my ( $k, $v )( $merged->%* ) {
            $ENV{$k} = $v;
        }
        Cygwin::sync_winenv() if $^O eq 'cygwin' && defined &Cygwin::sync_winenv;
        return $merged;
    }

    sub lock ( $first, @rest ) {
        my ( $self,  @args ) = _dispatch( $first, @rest );
        my ( $specs, $opts ) = $self->_split_specs_and_opts(@args);
        my $file     = delete $opts->{file}     // delete $opts->{lockfile} // 'xeno.lock';
        my $merge    = delete $opts->{merge}    // false;
        my $no_write = delete $opts->{no_write} // false;
        die "lock() requires at least one spec\n" unless @$specs;
        my $resolver = $self->_make_resolver(%$opts);
        my $plan     = $resolver->plan(@$specs);
        my $new_lock = Xeno::Lockfile->from_plan($plan);

        if ( $merge && -f $file ) {
            my $existing = Xeno::Lockfile->read_file($file);
            $new_lock = $existing->merge( $new_lock, overwrite => true );
        }
        $new_lock->write_file($file) unless $no_write;
        return $new_lock;
    }

    sub install_locked ( $first, @rest ) {
        my ( $self,  @args ) = _dispatch( $first, @rest );
        my ( $files, $opts ) = $self->_split_specs_and_opts(@args);
        my $file = $files->[0] // $opts->{lockfile} // 'xeno.lock';
        return $self->install( %$opts, locked => true, lockfile => $file );
    }

    sub list ( $first, @rest ) {
        my ( $self, @args ) = _dispatch( $first, @rest );
        my $pos_name;
        $pos_name = shift @args if @args % 2 == 1 && !ref( $args[0] );
        my %opts  = ( @args == 1 && ref( $args[0] ) eq 'HASH' ) ? $args[0]->%* : @args;
        my $name  = $opts{name} // $pos_name;
        my @items = map { $_->{receipt} } $self->store->list_installed($name);
        @items = grep { ( $_->version // '' ) eq $opts{version} } @items if defined $opts{version};
        @items = grep { ( $_->abi_key // '' ) eq $opts{abi_key} } @items if defined $opts{abi_key};
        return @items;
    }

    sub export_package ( $first, @rest ) {
        my ( $self, $target, $dest, %opts ) = _dispatch( $first, @rest );
        die "export_package() requires a target and destination\n" unless defined $target && defined $dest;
        my $receipt = $target isa Xeno::Receipt ? $target : $self->store->find_by_digest($target);
        if ( !defined $receipt && !ref($target) && $target =~ /\A[0-9a-f]{6,64}\z/i ) {
            my @m = grep { defined( $_->digest ) && index( lc( $_->digest ), lc($target) ) == 0 } map { $_->{receipt} } $self->store->list_installed;
            $receipt = $m[0] if @m == 1;
        }
        $receipt //= scalar $self->receipt( $target, %opts );
        return $self->store->export_slot( $receipt, $dest );
    }

    sub import_package ( $first, @rest ) {
        my ( $self, $src, %opts ) = _dispatch( $first, @rest );
        die "import_package() requires a bundle path\n" unless defined $src;
        return $self->store->import_slot( $src, %opts );
    }

    sub update ( $first, @rest ) {
        my ( $self, %opts ) = _dispatch( $first, @rest );
        return $self->repo->update(%opts);
    }

    sub search ( $first, @rest ) {
        my ( $self, $pattern, %opts ) = _dispatch( $first, @rest );
        $pattern //= '';
        return $self->repo->search( $pattern, %opts );
    }

    method clone_with (%ov) {
        return __CLASS__->new(
            store      => exists $ov{store}      ? $ov{store}      : $store,
            target_abi => exists $ov{target_abi} ? $ov{target_abi} : $target_abi,
            host_abi   => exists $ov{host_abi}   ? $ov{host_abi}   : $host_abi,
            no_system  => exists $ov{no_system}  ? $ov{no_system}  : $no_system,
            dist_dirs  => exists $ov{dist_dirs}  ? $ov{dist_dirs}  : $dist_dirs,
            xeno_dirs  => exists $ov{xeno_dirs}  ? $ov{xeno_dirs}  : $xeno_dirs,
            repo_dir   => exists $ov{repo_dir}   ? $ov{repo_dir}   : $repo_dir,
            repo       => exists $ov{repo}       ? $ov{repo}       : $repo,
            probe_opts => exists $ov{probe_opts} ? $ov{probe_opts} : $probe_opts,
            cmd_runner => exists $ov{cmd_runner} ? $ov{cmd_runner} : $cmd_runner
        );
    }
};
#
1;
