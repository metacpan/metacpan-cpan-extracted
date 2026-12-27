use lib '../../../lib';

package Dist::Build::Xeno v0.0.3 {
    use v5.40;
    use experimental qw[builtin];
    use parent 'ExtUtils::Builder::Planner::Extension';
    use Carp         qw[croak];
    use Config       qw[%Config];
    use Scalar::Util qw[refaddr];
    use Xeno;
    use Xeno::ABI;
    use Xeno::Meta;
    use Xeno::Util;
    #
    my %PLANNER_STATE;
    my sub _add_define ( $defs, $raw ) {
        return unless defined $raw && $raw ne '';
        ( my $d = $raw ) =~ s{\A[-\/]D}{}i;
        if ( $d =~ /\A([^=]+)=(.*)\z/s ) {
            $defs->{$1} //= $2;
        }
        elsif ( $d ne '' ) {
            $defs->{$d} //= undef;
        }
    }
    my sub _resolve_meta_path ($meta_arg) {
        return undef unless defined $meta_arg && $meta_arg ne '';
        return $meta_arg                        if !ref($meta_arg) && -f $meta_arg;
        return Xeno::Meta->find_meta($meta_arg) if !ref($meta_arg) && -d $meta_arg;
        return Xeno::Meta->find_meta('.');
    }
    my sub _merge_xs_hashes ( $base, $extra ) {
        my %merged = %$base;
        for my $k (qw[include_dirs library_dirs extra_compiler_flags extra_linker_flags]) {
            my @vals = ( @{ $merged{$k} // [] }, @{ $extra->{$k} // [] } );
            $merged{$k} = [ Xeno::Util::dedup_first(@vals) ] if @vals;
        }
        if ( $merged{libraries} || $extra->{libraries} ) {
            my @libs = ( @{ $extra->{libraries} // [] }, @{ $merged{libraries} // [] } );
            $merged{libraries} = [ Xeno::Util::dedup_last(@libs) ] if @libs;
        }
        if ( $merged{defines} || $extra->{defines} ) {
            $merged{defines} = { %{ $merged{defines} // {} }, %{ $extra->{defines} // {} } };
        }
        for my $k ( keys %$extra ) {
            next if $k =~ /\A(?:include_dirs|library_dirs|libraries|defines|extra_compiler_flags|extra_linker_flags)\z/;
            $merged{$k} = $extra->{$k};
        }
        return %merged;
    }

    sub add_methods ( $self, $planner, %args ) {
        my $pid = refaddr($planner);
        $PLANNER_STATE{$pid} = {};
        $planner->add_delegate(
            use_xeno => sub ( $planner, @args ) {
                my ( @specs, %opts );
                while (@args) {
                    my $k = shift @args;
                    if ( ref($k) eq 'HASH' ) {
                        %opts = ( %opts, %$k );
                    }
                    elsif ( !ref($k) &&
                        defined($k) &&
                        $k
                        =~ /\A(?:alien|external|pkg_config|meta|extra_compiler_flags|extra_linker_flags|skip_install|host_abi|xs_abi|rpath|static)\z/
                        && @args ) {
                        $opts{$k} = shift @args;
                    }
                    else {
                        push @specs, $k;
                    }
                }
                my $alien        = delete $opts{alien} // delete $opts{external};
                my $pkg_config   = delete $opts{pkg_config};
                my $meta         = delete $opts{meta};
                my $extra_cc     = delete $opts{extra_compiler_flags};
                my $extra_ld     = delete $opts{extra_linker_flags};
                my $skip_install = delete $opts{skip_install};
                my $rpath        = delete $opts{rpath};
                my $static       = delete $opts{static};
                my $host_abi     = delete $opts{host_abi} // Xeno::ABI->host_abi;
                my $xs_abi       = delete $opts{xs_abi}   // Xeno::ABI->perl_abi;
                my $call_if      = sub ( $method, @values ) {
                    return unless @values;
                    $planner->$method(@values) if $planner->can($method);
                };
                my ( @include_dirs, @cflags, @library_dirs, @libraries, @ldflags, %defines, @tool_specs, %meta_ov );

                # Read x_xeno from META.json / MYMETA.json
                if ( defined $meta ) {
                    my $meta_path = _resolve_meta_path($meta)         // croak "use_xeno: cannot locate META.json or MYMETA.json";
                    my $xeno_meta = Xeno::Meta->from_file($meta_path) // croak "use_xeno: no 'x_xeno' section found in '$meta_path'";
                    my $resolved  = $xeno_meta->resolve_specs( $xs_abi, host_abi => $host_abi );
                    push @specs,      @{ $resolved->{requires}      // [] };
                    push @tool_specs, @{ $resolved->{requires_tool} // [] };
                    $meta_ov{dist_dirs} = [ $xeno_meta->base_dir ];
                    if ( defined( $resolved->{xeno_dir} ) && $resolved->{xeno_dir} ne '' ) {
                        $meta_ov{dist_xeno_dirs} = [ $resolved->{xeno_dir} ];
                        $meta_ov{xeno_dirs}      = [ $resolved->{xeno_dir} ];
                    }
                }

                # Alien:: modules (based on Dist::Build::XS::Alien)
                if ( defined $alien ) {
                    my @aliens = ref($alien) eq 'ARRAY' ? @$alien : ($alien);
                    for my $a (@aliens) {
                        my $mod = $a =~ /::/ ? $a : "Alien::$a";
                        eval { builtin::load_module($mod); 1 } or croak "use_xeno: cannot load Alien module '$mod': $@";
                        my $itype      = eval { $mod->install_type } // '';
                        my $use_static = ( $static || $itype eq 'share' ) && $mod->can('cflags_static') && $mod->can('libs_static');
                        my $raw_cf     = $use_static ? $mod->cflags_static : $mod->cflags;
                        my $raw_lf     = $use_static ? $mod->libs_static   : $mod->libs;
                        my @cf_toks    = split_like_shell($raw_cf);
                        for ( my $i = 0; $i < @cf_toks; $i++ ) {
                            my $flag = $cf_toks[$i];
                            if    ( $flag eq '-I' && $i + 1 < @cf_toks ) { push @include_dirs, $cf_toks[ ++$i ]; }
                            elsif ( $flag =~ s/\A(?:-I|-isystem)// )     { push @include_dirs, $flag; }
                            elsif ( $flag eq '-D' && $i + 1 < @cf_toks ) { _add_define( \%defines, $cf_toks[ ++$i ] ); }
                            elsif ( $flag =~ /\A[-\/]D/i )               { _add_define( \%defines, $flag ); }
                            else                                         { push @cflags, $flag; }
                        }
                        my @lf_toks = split_like_shell($raw_lf);
                        for ( my $i = 0; $i < @lf_toks; $i++ ) {
                            my $flag = $lf_toks[$i];
                            if    ( $flag eq '-L' && $i + 1 < @lf_toks ) { push @library_dirs, $lf_toks[ ++$i ]; }
                            elsif ( $flag =~ s/\A-L// )                  { push @library_dirs, $flag; }
                            elsif ( $flag eq '-l' && $i + 1 < @lf_toks ) { push @libraries,    $lf_toks[ ++$i ]; }
                            elsif ( $flag =~ s/\A-l// )                  { push @libraries,    $flag; }
                            else                                         { push @ldflags,      $flag; }
                        }
                    }
                }

                # pkg-config (based on Dist::Build::XS::PkgConfig)
                if ( defined $pkg_config ) {
                    my @pcs = ref($pkg_config) eq 'ARRAY' ? @$pkg_config : ($pkg_config);
                    for my $pc_entry (@pcs) {
                        my ( $pc_name, $min_ver, $pc_static )
                            = ref($pc_entry) eq 'HASH' ? ( $pc_entry->{library}, $pc_entry->{min_version}, $pc_entry->{static} ) :
                            ( $pc_entry, undef, $static );
                        croak "use_xeno: pkg_config hash requires 'library'" unless defined $pc_name && $pc_name ne '';
                        if ( defined $min_ver ) {
                            my ( undef, $vrc ) = Xeno::Util::capture_cmd( 'pkg-config', "--atleast-version=$min_ver", $pc_name );
                            croak "use_xeno: pkg-config '$pc_name' does not satisfy version >= $min_ver" unless $vrc == 0;
                        }
                        my @pc_flags = ( '--cflags', '--libs', ( $pc_static ? ('--static') : () ), $pc_name );
                        my ( $out, $rc ) = Xeno::Util::capture_cmd( 'pkg-config', @pc_flags );
                        croak "use_xeno: pkg-config failed for '$pc_name' (exit $rc)" unless $rc == 0;
                        my @toks = split_like_shell($out);
                        for ( my $i = 0; $i < @toks; $i++ ) {
                            my $flag = $toks[$i];
                            if    ( $flag eq '-I' && $i + 1 < @toks )         { push @include_dirs, $toks[ ++$i ]; }
                            elsif ( $flag =~ s/\A(?:-I|-isystem)// )          { push @include_dirs, $flag; }
                            elsif ( $flag eq '-D' && $i + 1 < @toks )         { _add_define( \%defines, $toks[ ++$i ] ); }
                            elsif ( $flag =~ /\A[-\/]D/i )                    { _add_define( \%defines, $flag ); }
                            elsif ( $flag eq '-L' && $i + 1 < @toks )         { push @library_dirs, $toks[ ++$i ]; }
                            elsif ( $flag =~ s/\A-L// )                       { push @library_dirs, $flag; }
                            elsif ( $flag eq '-l' && $i + 1 < @toks )         { push @libraries,    $toks[ ++$i ]; }
                            elsif ( $flag =~ s/\A-l// )                       { push @libraries,    $flag; }
                            elsif ( $flag =~ /\A(?:-Wl,|-pthread\z)/ )        { push @ldflags,      $flag; }
                            elsif ( $flag eq '-framework' && $i + 1 < @toks ) { push @ldflags,      $flag, $toks[ ++$i ]; }
                            else                                              { push @cflags, $flag; }
                        }
                    }
                }

                # Install/resolve Xeno library specs (xs_abi)
                if ( !$skip_install && @specs ) {
                    my $xeno    = Xeno->default;
                    my $msvc    = ( $xs_abi->is_windows && !$xs_abi->is_mingw ) ? true : false;
                    my $receipt = scalar $xeno->install( \@specs, abi => $xs_abi, %meta_ov );
                    if ( defined $receipt ) {
                        push @include_dirs, $receipt->include_dirs;
                        push @cflags,       $receipt->cflags;
                        _add_define( \%defines, $_ ) for $receipt->defines;
                        push @library_dirs, $receipt->lib_dirs;
                        push @libraries,    $receipt->libs;
                        my %ld_opts = (
                            msvc => $msvc,
                            os   => $xs_abi->os,
                            ( defined($static) ? ( static => $static ) : () ), ( defined($rpath) ? ( rpath => $rpath ) : () )
                        );
                        for my $lf ( $receipt->ldflags_list(%ld_opts) ) {
                            next if $lf =~ /\A(?:-L|\/LIBPATH:)/i;
                            push @ldflags, $lf;
                        }
                    }
                }

                # Resolve host build tools (requires_tool, host_abi) and expose on PATH
                if ( !$skip_install && @tool_specs ) {
                    my $xeno = Xeno->default;
                    my $sep  = Xeno::Util::is_windows_os($^O) ? ';' : $Config{path_sep};
                    my @tdirs;
                    for my $spec_str (@tool_specs) {
                        my $tool_receipt = $xeno->resolve( $spec_str, abi => $host_abi, %meta_ov );
                        push @tdirs, $tool_receipt->bin_dirs;
                    }
                    if (@tdirs) {
                        my @cur = defined( $ENV{PATH} ) && $ENV{PATH} ne '' ? split( /\Q$sep\E/, $ENV{PATH} ) : ();
                        $ENV{PATH} = join( $sep, Xeno::Util::dedup_first( @tdirs, @cur ) );
                    }
                }

                # Extra caller flags
                push @cflags,  @$extra_cc if $extra_cc && ref($extra_cc) eq 'ARRAY';
                push @ldflags, @$extra_ld if $extra_ld && ref($extra_ld) eq 'ARRAY';
                @include_dirs = Xeno::Util::dedup_first(@include_dirs);
                @cflags       = Xeno::Util::dedup_first(@cflags);
                @library_dirs = Xeno::Util::dedup_first(@library_dirs);
                @libraries    = Xeno::Util::dedup_last(@libraries);
                @ldflags      = Xeno::Util::dedup_first(@ldflags);

                # Optional custom/mock planner delegates
                $call_if->( 'add_include_dirs', @include_dirs ) if @include_dirs;
                $call_if->( 'add_cflags',       @cflags )       if @cflags;
                $call_if->( 'add_defines',      %defines )      if %defines;
                $call_if->( 'add_lib_dirs',     @library_dirs ) if @library_dirs;
                $call_if->( 'add_libs',         @libraries )    if @libraries;
                $call_if->( 'add_library_dirs', @library_dirs ) if @library_dirs;
                $call_if->( 'add_libraries',    @libraries )    if @libraries;
                $call_if->( 'add_ldflags',      @ldflags )      if @ldflags;
                my %xs_opts = (
                    ( @include_dirs ? ( include_dirs         => \@include_dirs ) : () ),
                    ( @library_dirs ? ( library_dirs         => \@library_dirs ) : () ),
                    ( @libraries    ? ( libraries            => \@libraries )    : () ),
                    ( %defines      ? ( defines              => \%defines )      : () ),
                    ( @cflags       ? ( extra_compiler_flags => \@cflags )       : () ),
                    ( @ldflags      ? ( extra_linker_flags   => \@ldflags )      : () )
                );
                $PLANNER_STATE{$pid} = { _merge_xs_hashes( $PLANNER_STATE{$pid} // {}, \%xs_opts ) };
                return %xs_opts;
            }
        );

        # Convenience delegate combining accumulated/inline Xeno flags with Dist::Build::XS::add_xs
        $planner->add_delegate(
            xeno_xs => sub ( $planner, %xs_args ) {
                croak "xeno_xs requires Dist::Build::XS (call load_extension('Dist::Build::XS') first)" unless $planner->can('add_xs');
                my $xeno_spec = delete $xs_args{xeno};
                if ( defined $xeno_spec ) {
                    $planner->use_xeno( ref($xeno_spec) eq 'ARRAY' ? @$xeno_spec : ($xeno_spec) );
                }
                my %from_xeno = %{ $PLANNER_STATE{$pid} // {} };
                my %final     = _merge_xs_hashes( \%from_xeno, \%xs_args );
                return $planner->add_xs(%final);
            }
        );
        return;
    }

    sub import ( $class, @args ) {
        return unless @args;
        no strict 'refs';
        my $caller = caller();
        for my $name (@args) {
            if ( my $code = $class->can($name) ) {
                *{ $caller . '::' . $name } = $code;
            }
            else {
                croak qq["$name" is not exported by $class];
            }
        }
        return;
    }

    sub split_like_shell ($string) {
        return () unless defined $string && length $string;
        my @words;
        my $cur   = '';
        my $quote = undef;
        my $has   = false;
        my $len   = length $string;
        for ( my $i = 0; $i < $len; $i++ ) {
            my $ch = substr( $string, $i, 1 );
            if ( defined $quote ) {
                if ( $ch eq '\\' && $quote eq '"' && $i + 1 < $len ) {
                    $cur .= substr( $string, ++$i, 1 );
                    $has = true;
                    next;
                }
                if ( $ch eq $quote ) {
                    $quote = undef;
                    next;
                }
                $cur .= $ch;
                $has = true;
            }
            elsif ( $ch eq '"' || $ch eq q{'} ) {
                $quote = $ch;
                $has   = true;
            }
            elsif ( $ch eq '\\' && $i + 1 < $len ) {
                $cur .= substr( $string, ++$i, 1 );
                $has = true;
            }
            elsif ( $ch =~ /\s/ ) {
                if ($has) {
                    push @words, $cur;
                    $cur = '';
                    $has = false;
                }
            }
            else {
                $cur .= $ch;
                $has = true;
            }
        }
        push @words, $cur if $has;
        return @words;
    }
};
#
1;
