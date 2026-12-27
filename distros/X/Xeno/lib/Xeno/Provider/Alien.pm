use v5.40;
use experimental qw[class builtin];
#
class Xeno::Provider::Alien v0.0.3 : isa(Xeno::Provider) {
    use Config qw[%Config];
    use File::Spec;
    use Xeno::ABI;
    use Xeno::Provider;
    use Xeno::Receipt;
    use Xeno::Spec;
    use Xeno::Util;
    use Xeno::Version;
    #
    my $METACPAN_SEARCH_URL
        = 'https://fastapi.metacpan.org/v1/release/_search' .
        '?q=status:latest+AND+distribution:Alien-*' .
        '&_source=distribution,version,abstract,author,license,resources&size=500';
    field $include_inc : param = true;
    field $_catalog_cache = undef;
    #
    method id ()                 {'alien'}
    method is_system_mutating () {false}
    method supports_cross ()     {false}
    method available ()          {true}

    method cpanm_bin () {
        return $self->bin_path if defined $self->bin_path && $self->bin_path ne '';
        return $self->find_bin('cpanm');
    }
    my sub split_flags ($str) {
        return () unless defined $str && $str =~ /\S/;
        my @tokens;
        my $cur    = '';
        my $in_tok = false;
        my $quote  = undef;
        my $len    = length($str);
        for ( my $i = 0; $i < $len; $i++ ) {
            my $ch = substr( $str, $i, 1 );
            if ( defined $quote ) {
                if ( $ch eq $quote ) { $quote = undef }
                else                 { $cur .= $ch }
                $in_tok = true;
            }
            elsif ( $ch eq '"' || $ch eq "'" ) {
                $quote  = $ch;
                $in_tok = true;
            }
            elsif ( $ch =~ /\s/ ) {
                if ($in_tok) {
                    push @tokens, $cur;
                    $cur    = '';
                    $in_tok = false;
                }
            }
            else {
                $cur .= $ch;
                $in_tok = true;
            }
        }
        push @tokens, $cur if $in_tok;
        return @tokens;
    }
    my sub compile_search_re ($query) {
        my $s = $query // '';
        $s =~ s/\AAlien(?:::|-)//i;
        $s =~ s/::/-/g;
        return ( qr//, false ) if $s eq '';
        if ( $s =~ /[*?]/ ) {
            my $re = '';
            for my $ch ( split //, $s ) {
                if    ( $ch eq '*' ) { $re .= '.*' }
                elsif ( $ch eq '?' ) { $re .= '.' }
                else                 { $re .= quotemeta($ch) }
            }
            return ( qr/\A$re\z/i, true );
        }
        return ( qr/\Q$s\E/i, false );
    }
    my sub resolve_alien_module ($name) {
        my @candidates = $name =~ /\AAlien::/ ? ($name) : ("Alien::$name");
        if ( $name !~ /::/ && $name =~ /\A[a-z]/ ) {
            push @candidates, 'Alien::' . ucfirst($name);
        }
        for my $mod (@candidates) {
            return $mod if $mod->can('cflags') && $mod->can('libs');
            my $loaded = true;
            try { builtin::load_module($mod) } catch ($e) {
                $loaded = false;
            };
            return $mod if $loaded && $mod->can('cflags') && $mod->can('libs');
        }
        return undef;
    }

    method _receipt_from_module ( $mod, $spec, %opts ) {
        my $inv = $mod;
        my $ver;
        try {
            $ver = $inv->version if $inv->can('version');
        }
        catch ($e) {
            try {
                if ( $mod->can('new') ) {
                    $inv = $mod->new;
                    $ver = $inv->version if $inv->can('version');
                }
            }
            catch ($e2) { };
        }
        $ver = defined($ver) && $ver =~ /\S/ ? trim("$ver") : undef;
        if ( $spec->has_version ) {
            return undef unless defined $ver;
            my $norm = $self->normalize_version($ver) // $ver;
            my $ok   = false;
            try { $ok = $spec->matches_version($norm) } catch ($e) {
                $ok = false
            };
            return undef unless $ok;
        }
        my $itype      = $inv->can('install_type')                      ? ( $inv->install_type // 'system' ) : 'system';
        my $source     = $itype eq 'share'                              ? 'sandbox'                          : 'system';
        my $prefix     = ( $itype eq 'share' && $inv->can('dist_dir') ) ? $inv->dist_dir                     : undef;
        my $cflags_raw = $opts{static} && $inv->can('cflags_static')    ? $inv->cflags_static                : $inv->cflags;
        my $libs_raw   = $opts{static} && $inv->can('libs_static')      ? $inv->libs_static                  : $inv->libs;
        my ( @inc, @def, @cflags );
        for my $tok ( split_flags( $cflags_raw // '' ) ) {
            if    ( $tok =~ /\A-I(.+)\z/ ) { push @inc,    File::Spec->canonpath($1) }
            elsif ( $tok =~ /\A-D(.+)\z/ ) { push @def,    $1 }
            else                           { push @cflags, $tok }
        }
        my ( @ldirs, @libs, @ldflags );
        for my $tok ( split_flags( $libs_raw // '' ) ) {
            if    ( $tok =~ /\A-L(.+)\z/ ) { push @ldirs,   File::Spec->canonpath($1) }
            elsif ( $tok =~ /\A-l(.+)\z/ ) { push @libs,    $1 }
            else                           { push @ldflags, $tok }
        }
        my @shared = $inv->can('dynamic_libs')    ? grep { defined && $_ ne '' } $inv->dynamic_libs : ();
        my @bins   = $inv->can('bin_dir')         ? grep { defined && $_ ne '' } $inv->bin_dir      : ();
        my $kind   = ( @libs || @shared || @inc ) ? ( ( @libs || @shared ) ? 'library' : 'header_only' ) : 'binary';
        my $abi    = $opts{abi} // Xeno::ABI->host_abi;
        return Xeno::Receipt->new(
            name         => $spec->name,
            version      => $ver,
            kind         => $kind,
            source       => $source,
            provider     => $self->id,
            abi_key      => $abi->abi_key($kind),
            prefix       => $prefix,
            bin_dirs     => \@bins,
            include_dirs => \@inc,
            defines      => \@def,
            cflags       => \@cflags,
            lib_dirs     => \@ldirs,
            libs         => \@libs,
            ldflags      => \@ldflags,
            shared_libs  => \@shared
        );
    }

    method _scan_local_inc ($re) {
        my %seen;
        my @hits;
        for my $inc (@INC) {
            next if !defined($inc) || ref($inc);
            my $adir = File::Spec->catdir( $inc, 'Alien' );
            next unless -d $adir;
            opendir my $dh, $adir or next;
            my @files = sort grep { /\.pm\z/ && -f File::Spec->catfile( $adir, $_ ) } readdir $dh;
            closedir $dh;
            for my $f (@files) {
                ( my $short = $f ) =~ s/\.pm\z//;
                next if $short eq 'Base' || $short eq 'Build' || $short eq 'Role';
                next unless $short =~ $re;
                next if $seen{ lc($short) }++;
                my $ver;
                my $mod = "Alien::$short";
                my $ok  = true;
                try { builtin::load_module($mod) } catch ($e) {
                    $ok = false
                };
                if ($ok) {
                    my $v;
                    try { $v = $mod->version if $mod->can('version') } catch ($e) {
                        try { $v = $mod->new->version if $mod->can('new') && $mod->can('version') } catch ($e2) {
                        };
                    };
                    if ( !defined $v && $mod->can('VERSION') ) {
                        try { $v = $mod->VERSION } catch ($e) {
                        };
                    }
                    $ver = defined($v) && $v =~ /\S/ ? trim("$v") : undef;
                }
                push @hits,
                    {
                    name        => $short,
                    version     => $ver,
                    description => "Alien::$short (installed locally)",
                    provider    => $self->id,
                    repo        => 'local-alien'
                    };
            }
        }
        return @hits;
    }

    method search ( $query, %opts ) {
        my ( $re, $is_glob ) = compile_search_re($query);
        my @hits;
        my %seen;
        if ( $opts{include_inc} // $include_inc ) {
            for my $h ( $self->_scan_local_inc($re) ) {
                $seen{ lc( $h->{name} ) } = true;
                push @hits, $h;
            }
        }
        if ( !$self->fetch->offline && !$opts{local_only} ) {
            my $data = $self->get_json( $METACPAN_SEARCH_URL, soft_offline => true );
            if ( ref($data) eq 'HASH' && ref( $data->{hits} ) eq 'HASH' && ref( $data->{hits}{hits} ) eq 'ARRAY' ) {
                for my $entry ( $data->{hits}{hits}->@* ) {
                    my $src  = $entry->{_source} // $entry->{fields} // next;
                    my $dist = ref( $src->{distribution} ) eq 'ARRAY' ? $src->{distribution}[0] : $src->{distribution};
                    my $ver  = ref( $src->{version} ) eq 'ARRAY'      ? $src->{version}[0]      : $src->{version};
                    my $abs  = ref( $src->{abstract} ) eq 'ARRAY'     ? $src->{abstract}[0]     : $src->{abstract};
                    next unless defined $dist && $dist =~ /\AAlien-(.+)\z/;
                    my $short = $1;
                    next if $short eq 'Base'        || $short eq 'Build';
                    my $matched = ( $short =~ $re ) || ( !$is_glob && defined($abs) && $abs =~ $re );
                    next unless $matched;
                    next if $seen{ lc($short) }++;
                    push @hits,
                        { name => $short, version => defined($ver) ? "$ver" : undef, description => $abs, provider => $self->id, repo => 'metacpan' };
                }
            }
        }
        return sort { lc( $a->{name} ) cmp lc( $b->{name} ) } @hits;
    }

    method _query_metacpan_dist ($spec) {
        return undef if $self->fetch->offline;
        ( my $short = $spec->name )    =~ s/\AAlien(?:::|-)//i;
        ( my $dist  = "Alien-$short" ) =~ s/::/-/g;
        my $fetch_versions = sub ($target_dist) {
            my $url
                = "https://fastapi.metacpan.org/v1/release/_search?q=distribution:$target_dist&_source=distribution,version,abstract,author,license,resources&size=50";
            my $data = $self->get_json($url);
            return () unless ref($data) eq 'HASH' && ref( $data->{hits} ) eq 'HASH' && ref( $data->{hits}{hits} ) eq 'ARRAY';
            return $data->{hits}{hits}->@*;
        };
        my $actual_dist = $dist;
        my @hits        = $fetch_versions->($dist);
        if ( !@hits ) {
            if ( !defined $_catalog_cache ) {
                my $data = $self->get_json($METACPAN_SEARCH_URL);
                $_catalog_cache = $data->{hits}{hits} if ref($data) eq 'HASH' && ref( $data->{hits} ) eq 'HASH';
            }
            if ( ref($_catalog_cache) eq 'ARRAY' ) {
                my $want_lc = lc($dist);
                for my $entry (@$_catalog_cache) {
                    my $src = $entry->{_source} // next;
                    my $d   = ref( $src->{distribution} ) eq 'ARRAY' ? $src->{distribution}[0] : $src->{distribution};
                    next unless defined $d && lc($d) eq $want_lc;
                    $actual_dist = $d;
                    @hits        = $spec->has_version ? $fetch_versions->($actual_dist) : ($entry);
                    last;
                }
            }
        }
        return undef unless @hits;
        my %src_by_ver;
        for my $entry (@hits) {
            my $s = $entry->{_source} // {};
            my $v = $s->{version}     // next;
            $v = $v->[0] if ref($v) eq 'ARRAY';
            $src_by_ver{"$v"} //= $s;
        }
        my $best = $self->select_best_version( $spec, keys %src_by_ver ) // return undef;
        ( my $actual_mod = $actual_dist ) =~ s/-/::/g;
        my $top_src = $src_by_ver{$best} // {};
        my $lic     = ref( $top_src->{license} ) eq 'ARRAY' ? $top_src->{license}[0] : $top_src->{license};
        my $hp      = $top_src->{resources}{homepage} // "https://metacpan.org/dist/$actual_dist";
        return {
            dist        => $actual_dist,
            module      => $actual_mod,
            version     => $best,
            description => $top_src->{abstract},
            homepage    => $hp,
            license     => $lic,
            authors     =>
                [ ref( $top_src->{author} ) eq 'ARRAY' ? $top_src->{author}->@* : ( defined( $top_src->{author} ) ? ( $top_src->{author} ) : () ) ]
        };
    }

    method _probe_staged_subprocess ( $mod, $p5lib, $spec, %opts ) {
        my $p5arch = File::Spec->catdir( $p5lib, $Config{archname} );
        my $static = $opts{static} ? 1 : 0;
        my $code   = q{
               use JSON::PP ();
               my ($mod, $static) = @ARGV;
               eval "require $mod; 1" or die $@;
               my $inv = $mod;
               my $ver = eval { $inv->version };
               if ( !defined $ver && $mod->can('new') ) {
                   $inv = eval { $mod->new } // $mod;
                   $ver = eval { $inv->version };
               }
               my $cf = ( $static && $inv->can('cflags_static') ) ? eval { $inv->cflags_static } : eval { $inv->cflags };
               my $lf = ( $static && $inv->can('libs_static') )   ? eval { $inv->libs_static }   : eval { $inv->libs };
               print JSON::PP::encode_json({
                   version      => defined($ver) ? "$ver" : undef,
                   install_type => ( $inv->can('install_type') ? $inv->install_type : 'system' ),
                   dist_dir     => ( $inv->can('dist_dir')     ? eval { $inv->dist_dir } : undef ),
                   cflags       => $cf // '',
                   libs         => $lf // '',
                   dynamic_libs => [ $inv->can('dynamic_libs') ? eval { $inv->dynamic_libs } : () ],
                   bin_dir      => [ $inv->can('bin_dir')      ? eval { $inv->bin_dir }      : () ],
               });
           };
        my ( $out, $rc ) = Xeno::Util::capture_cmd( $^X, '-I' . $p5lib, '-I' . $p5arch, '-e', $code, $mod, $static );
        return undef unless $rc == 0 && $out =~ /\A\s*\{/;
        my $d   = eval { Xeno::Util::decode_json( $out, utf8 => ( utf8::is_utf8($out) ? false : true ) ) } // return undef;
        my $ver = defined( $d->{version} ) && $d->{version} =~ /\S/ ? trim("$d->{version}") : undef;

        if ( $spec->has_version ) {
            return undef unless defined $ver;
            my $norm = $self->normalize_version($ver) // $ver;
            return undef unless eval { $spec->matches_version($norm) };
        }
        my ( @inc, @def, @cflags );
        for my $tok ( split_flags( $d->{cflags} // '' ) ) {
            if    ( $tok =~ /\A-I(.+)\z/ ) { push @inc,    File::Spec->canonpath($1) }
            elsif ( $tok =~ /\A-D(.+)\z/ ) { push @def,    $1 }
            else                           { push @cflags, $tok }
        }
        my ( @ldirs, @libs, @ldflags );
        for my $tok ( split_flags( $d->{libs} // '' ) ) {
            if    ( $tok =~ /\A-L(.+)\z/ ) { push @ldirs,   File::Spec->canonpath($1) }
            elsif ( $tok =~ /\A-l(.+)\z/ ) { push @libs,    $1 }
            else                           { push @ldflags, $tok }
        }
        my @shared = grep { defined && $_ ne '' } ( $d->{dynamic_libs} // [] )->@*;
        my @bins   = grep { defined && $_ ne '' } ( $d->{bin_dir}      // [] )->@*;
        my $kind   = ( @libs || @shared || @inc ) ? ( ( @libs || @shared ) ? 'library' : 'header_only' ) : 'binary';
        my $abi    = $self->normalize_abi( $opts{abi} );
        my $itype  = $d->{install_type} // 'system';
        return Xeno::Receipt->new(
            name         => $spec->name,
            version      => $ver,
            kind         => $kind,
            source       => ( $itype eq 'share' ? 'sandbox' : 'system' ),
            provider     => $self->id,
            abi_key      => $abi->abi_key($kind),
            prefix       => ( $itype eq 'share' ? $d->{dist_dir} : undef ),
            bin_dirs     => \@bins,
            include_dirs => \@inc,
            defines      => \@def,
            cflags       => \@cflags,
            lib_dirs     => \@ldirs,
            libs         => \@libs,
            ldflags      => \@ldflags,
            shared_libs  => \@shared
        );
    }

    method info ( $spec, %opts ) {
        $spec = Xeno::Spec->parse($spec) unless $spec isa Xeno::Spec;
        if ( my $mod = resolve_alien_module( $spec->name ) ) {
            my $r = $self->_receipt_from_module( $mod, $spec, %opts );
            return $r if defined $r;
        }
        if ( !$opts{local_only} && ( my $mc = $self->_query_metacpan_dist($spec) ) ) {
            my $abi = $self->normalize_abi( $opts{abi} );
            return Xeno::Receipt->new(
                name        => $spec->name,
                version     => $mc->{version},
                kind        => 'library',
                source      => 'sandbox',
                provider    => $self->id,
                abi_key     => $abi->abi_key('library'),
                description => $mc->{description},
                homepage    => $mc->{homepage},
                license     => $mc->{license},
                authors     => $mc->{authors},
                metadata    => { alien_module => $mc->{module}, alien_dist => $mc->{dist} }
            );
        }
        return undef;
    }

    method install ( $spec, %opts ) {
        $spec = Xeno::Spec->parse($spec) unless $spec isa Xeno::Spec;
        my $abi = $self->normalize_abi( $opts{abi} );
        if ( my $mod = resolve_alien_module( $spec->name ) ) {
            my $r = $self->_receipt_from_module( $mod, $spec, %opts, abi => $abi );
            return $r if defined $r;
        }
        my $cpanm = $self->cpanm_bin // die "Alien module for '" . $spec->to_string . "' is not installed and 'cpanm' is not available on PATH\n";
        ( my $short = $spec->name ) =~ s/\AAlien(?:::|-)//i;
        my $info    = $self->info( $spec, %opts, abi => $abi );
        my $mod     = ( defined($info) && $info->metadata->{alien_module} ) ? $info->metadata->{alien_module} : "Alien::$short";
        my $ver     = defined($info)                                        ? $info->version                  : undef;
        my $pkg_arg = defined($ver)                                         ? "$mod\@$ver"                    : $mod;
        return $self->install_staged(
            name      => $spec->name,
            version   => ( $ver // '0.0.0' ),
            kind      => 'library',
            abi       => $abi,
            options   => $spec->options,
            xeno_hash => "alien:$mod:" . ( $ver // 'latest' ),
            ( defined($info) && defined( $info->description ) ? ( description => $info->description ) : () ),
            ( defined($info) && defined( $info->homepage )    ? ( homepage    => $info->homepage )    : () ),
            ( defined($info) && defined( $info->license )     ? ( license     => $info->license )     : () ),
            ( defined($info) && ( $info->authors )            ? ( authors     => [ $info->authors ] ) : () ),
            builder => sub ($work) {
                my $stage = $work->{stage};
                my $p5lib = File::Spec->catdir( $stage, 'lib', 'perl5' );
                $self->run_cmd( $cpanm, '--notest', '-L', $stage, $pkg_arg ) or die "cpanm failed to install '$pkg_arg'\n";
                ( my $mod_rel = $mod ) =~ s{::}{/}g;
                $mod_rel .= '.pm';
                my $r;
                if ( exists $INC{$mod_rel} ) {
                    $r = $self->_probe_staged_subprocess( $mod, $p5lib, $spec, %opts, abi => $abi );
                }
                if ( !defined $r ) {
                    local @INC = ( $p5lib, File::Spec->catdir( $p5lib, $Config{archname} ), @INC );
                    my $loaded = resolve_alien_module($mod) // die "Installed '$mod' into '$stage' but could not load it from '$p5lib'\n";
                    $r = $self->_receipt_from_module( $loaded, $spec, %opts, abi => $abi );
                }
                die "Installed '$mod' failed version constraint '" . ( $spec->version_string // '*' ) . "'\n" unless defined $r;
                my $h = $r->to_hash;
                $h->{env}{PERL5LIB} = [$p5lib];
                return {
                    bin_dirs     => $h->{bin_dirs},
                    include_dirs => $h->{include_dirs},
                    lib_dirs     => $h->{lib_dirs},
                    defines      => $h->{defines},
                    cflags       => $h->{cflags},
                    ldflags      => $h->{ldflags},
                    libs         => $h->{libs},
                    shared_libs  => $h->{shared_libs},
                    env          => $h->{env}
                };
            }
        );
    }
};
#
1;
