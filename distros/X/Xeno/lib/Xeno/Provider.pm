use v5.40;
use experimental qw[class builtin];
#
class Xeno::Provider v0.0.3 {
    use File::Basename qw[dirname];
    use File::Spec;
    use Xeno::Util;
    #
    field $cmd_runner  : param : reader = undef;
    field $bin_path    : param : reader = undef;
    field $store       : param : reader = undef;
    field $fetch       : param : reader = undef;
    field $http_client : param = undef;
    ADJUST {
        $store //= do { require Xeno::Store; Xeno::Store->new };
        $fetch //= do {
            require Xeno::Fetch;
            Xeno::Fetch->new( defined($http_client) ? ( http_client => $http_client ) : () );
        };
    }
    #
    my sub norm_os_name ($raw) {
        my $o = lc( $raw // $^O );
        return 'windows' if $o eq 'mswin32' || $o eq 'win32';
        return 'macosx'  if $o eq 'darwin';
        return $o;
    }

    # Single source of truth for every provider's metadata, capabilities, and class
    my @REGISTRY = (
        { id => 'xeno', name => 'xeno', kind => 'sandbox', mode => 'native', system_mutating => false, supports_cross => true, os => ['all'] },
        { id => 'dist', name => 'dist', kind => 'sandbox', mode => 'native', system_mutating => false, supports_cross => true, os => ['all'] },
        {   id              => 'github',
            name            => 'github',
            class           => 'Xeno::Provider::Github',
            kind            => 'sandbox',
            mode            => 'native',
            system_mutating => false,
            supports_cross  => true,
            os              => ['all']
        },
        {   id              => 'xrepo',
            name            => 'xrepo',
            class           => 'Xeno::Provider::Xrepo',
            kind            => 'sandbox',
            mode            => 'cli',
            system_mutating => false,
            supports_cross  => true,
            os              => ['all'],
            aliases         => ['xmake']
        },
        {   id              => 'vcpkg',
            name            => 'vcpkg',
            class           => 'Xeno::Provider::Vcpkg',
            kind            => 'sandbox',
            mode            => 'cli',
            system_mutating => false,
            supports_cross  => true,
            os              => ['all']
        },
        {   id              => 'conan',
            name            => 'conan',
            class           => 'Xeno::Provider::Conan',
            kind            => 'sandbox',
            mode            => 'cli',
            system_mutating => false,
            supports_cross  => true,
            os              => ['all']
        },
        {   id              => 'conda',
            name            => 'conda',
            class           => 'Xeno::Provider::Conda',
            kind            => 'sandbox',
            mode            => 'cli',
            system_mutating => false,
            supports_cross  => true,
            os              => ['all'],
            aliases         => [qw(micromamba mamba)]
        },
        {   id              => 'scoop',
            name            => 'scoop',
            class           => 'Xeno::Provider::Scoop',
            kind            => 'sandbox',
            mode            => 'cli',
            system_mutating => false,
            supports_cross  => false,
            os              => ['windows']
        },
        {   id              => 'cargo',
            name            => 'cargo',
            class           => 'Xeno::Provider::Cargo',
            kind            => 'sandbox',
            mode            => 'cli',
            system_mutating => false,
            supports_cross  => true,
            os              => ['all']
        },
        {   id              => 'go',
            name            => 'go',
            class           => 'Xeno::Provider::Go',
            kind            => 'sandbox',
            mode            => 'cli',
            system_mutating => false,
            supports_cross  => true,
            os              => ['all']
        },
        {   id              => 'uv',
            name            => 'uv',
            class           => 'Xeno::Provider::Uv',
            kind            => 'sandbox',
            mode            => 'cli',
            system_mutating => false,
            supports_cross  => false,
            os              => ['all'],
            aliases         => ['pip']
        },
        {   id              => 'npm',
            name            => 'npm',
            class           => 'Xeno::Provider::Npm',
            kind            => 'sandbox',
            mode            => 'cli',
            system_mutating => false,
            supports_cross  => false,
            os              => ['all'],
            aliases         => ['bun']
        },
        {   id              => 'nuget',
            name            => 'nuget',
            class           => 'Xeno::Provider::Nuget',
            kind            => 'sandbox',
            mode            => 'native',
            system_mutating => false,
            supports_cross  => true,
            os              => ['all']
        },
        {   id              => 'nix',
            name            => 'nix',
            class           => 'Xeno::Provider::Nix',
            kind            => 'sandbox',
            mode            => 'cli',
            system_mutating => false,
            supports_cross  => false,
            os              => [qw(linux macosx)]
        },
        {   id              => 'pkgconfig',
            name            => 'pkgconfig',
            kind            => 'probe',
            mode            => 'native',
            system_mutating => false,
            supports_cross  => true,
            os              => ['all']
        },
        { id => 'cmake', name => 'cmake', kind => 'probe', mode => 'native', system_mutating => false, supports_cross => true, os => ['all'] },
        {   id              => 'alien',
            name            => 'alien',
            class           => 'Xeno::Provider::Alien',
            kind            => 'probe',
            mode            => 'native',
            system_mutating => false,
            supports_cross  => false,
            os              => ['all']
        },
        { id => 'system', name => 'system', kind => 'probe', mode => 'native', system_mutating => false, supports_cross => true, os => ['all'] },
        {   id              => 'apt',
            name            => 'apt',
            class           => 'Xeno::Provider::Apt',
            kind            => 'system',
            mode            => 'cli',
            system_mutating => true,
            supports_cross  => false,
            os              => [qw(linux android)]
        },
        {   id              => 'pacman',
            name            => 'pacman',
            class           => 'Xeno::Provider::Pacman',
            kind            => 'system',
            mode            => 'cli',
            system_mutating => true,
            supports_cross  => false,
            os              => [qw(linux windows)]
        },
        {   id              => 'brew',
            name            => 'brew',
            class           => 'Xeno::Provider::Brew',
            kind            => 'system',
            mode            => 'cli',
            system_mutating => true,
            supports_cross  => false,
            os              => [qw(macosx linux)]
        },
        {   id              => 'dnf',
            name            => 'dnf',
            class           => 'Xeno::Provider::Dnf',
            kind            => 'system',
            mode            => 'cli',
            system_mutating => true,
            supports_cross  => false,
            os              => ['linux']
        },
        {   id              => 'yum',
            name            => 'yum',
            class           => 'Xeno::Provider::Yum',
            kind            => 'system',
            mode            => 'cli',
            system_mutating => true,
            supports_cross  => false,
            os              => ['linux']
        },
        {   id              => 'apk',
            name            => 'apk',
            class           => 'Xeno::Provider::Apk',
            kind            => 'system',
            mode            => 'cli',
            system_mutating => true,
            supports_cross  => false,
            os              => ['linux']
        },
        {   id              => 'zypper',
            name            => 'zypper',
            class           => 'Xeno::Provider::Zypper',
            kind            => 'system',
            mode            => 'cli',
            system_mutating => true,
            supports_cross  => false,
            os              => ['linux']
        },
        {   id              => 'winget',
            name            => 'winget',
            class           => 'Xeno::Provider::Winget',
            kind            => 'system',
            mode            => 'cli',
            system_mutating => true,
            supports_cross  => false,
            os              => ['windows']
        },
        {   id              => 'pkg',
            name            => 'pkg',
            class           => 'Xeno::Provider::Pkg',
            kind            => 'system',
            mode            => 'cli',
            system_mutating => true,
            supports_cross  => false,
            os              => [qw(freebsd dragonfly)]
        }
    );
    my %BY_ID = do {
        my %m;
        for my $entry (@REGISTRY) {
            $m{ $entry->{id} } = $entry;
            for my $al ( ( $entry->{aliases} // [] )->@* ) {
                $m{$al} = $entry;
            }
        }
        %m;
    };

    sub registry ($class) {
        return map { +{ $_->%* } } @REGISTRY;
    }

    sub known_ids ($class) {
        return map { $_->{id} } @REGISTRY;
    }

    sub meta_for ( $class, $id ) {
        return undef unless defined $id;
        my $e = $BY_ID{ lc($id) } // return undef;
        return +{ $e->%* };
    }

    sub class_for ( $class, $id ) {
        return undef unless defined $id;
        my $e = $BY_ID{ lc($id) } // return undef;
        return $e->{class};
    }
    #
    method id ()                 { die "Provider subclass must implement id()\n" }
    method is_system_mutating () {false}
    method supports_cross ()     {false}
    method available ()          {false}
    method search  ( $query, %opts ) { () }
    method info    ( $spec, %opts )  {undef}
    method install ( $spec, %opts )  { die $self->id . " does not implement install()\n" }
    #
    method http_client () { $fetch->client }
    method get      ( $url, %opts ) { $fetch->get( $url, %opts ) }
    method get_json ( $url, %opts ) { $fetch->get_json( $url, %opts ) }

    method _find_bin_in_store ($bin) {
        return undef unless defined $bin && $bin ne '';
        my $sep     = Xeno::Util::is_windows_os($^O) ? ';' : ':';
        my @entries = eval { $self->store->list_installed };
        return undef unless @entries;
        my @ordered = ( ( grep { lc( $_->{receipt}->name // '' ) eq lc($bin) } @entries ),
            ( grep { lc( $_->{receipt}->name // '' ) ne lc($bin) } @entries ) );
        for my $entry (@ordered) {
            my $r     = $entry->{receipt};
            my @bdirs = grep { defined && $_ ne '' && -d $_ } $r->bin_dirs;
            if ( Xeno::Util::is_windows_os($^O) && defined $r->prefix && -d $r->prefix ) {
                for my $extra ( 'Scripts', File::Spec->catdir( 'Library', 'bin' ), '' ) {
                    my $ed = $extra eq '' ? $r->prefix : File::Spec->catdir( $r->prefix, $extra );
                    push @bdirs, $ed if -d $ed;
                }
                @bdirs = Xeno::Util::dedup_first(@bdirs);
            }
            next unless @bdirs;
            my $hit = Xeno::Util::find_in_env_path( $bin, { PATH => join( $sep, @bdirs ) }, $^O );
            if ( defined $hit && Xeno::Util::is_windows_os($^O) && $hit =~ /\.exe\z/i ) {
                my $bytes = eval { Xeno::Util::read_bytes($hit) };
                if ( defined $bytes && $bytes =~ m{(#!(?:")?[^"\r\n]*?[\\/]python(?:\.exe)?(?:")?)([^\r\n]*)(\r?\n)} ) {
                    my $old = "$1$2$3";
                    if ( $old =~ m{[\\/]\.work[\\/]} || $old =~ /<launcher_dir>\\python\.exe/ ) {
                        my $hdir = dirname($hit);
                        my $py_rel
                            = ( -f File::Spec->catfile( $hdir, 'python.exe' ) )    ? '<launcher_dir>\\python.exe' :
                            ( -f File::Spec->catfile( $r->prefix, 'python.exe' ) ) ? '<launcher_dir>\\..\\python.exe' :
                            undef;
                        my $orig_len = length($old);
                        my $eol      = $3;
                        my $target   = '#!"' . $py_rel . '"' . $2;
                        if ( length($target) + length($eol) <= $orig_len ) {
                            my $pad_len = $orig_len - length($target) - length($eol);
                            my $new     = $target . ( ' ' x $pad_len ) . $eol;
                            my $pos     = index( $bytes, $old );
                            if ( $pos >= 0 ) {
                                substr( $bytes, $pos, $orig_len, $new );
                                eval { Xeno::Util::write_bytes( $hit, $bytes ) };
                            }
                        }
                    }
                }
            }
            return $hit if defined $hit;
        }
        return undef;
    }

    method find_bin ($bin) {
        if ( defined $bin_path ) {
            return $bin_path->{$bin} if ref($bin_path) eq 'HASH';
            if ( $bin_path ne '' ) {
                return Xeno::Util::find_in_env_path( $bin, { PATH => $bin_path }, $^O ) if -d $bin_path;
                return $bin_path;
            }
        }
        return Xeno::Util::find_bin( $bin, $^O ) // $self->_find_bin_in_store($bin);
    }

    method capture (@cmd) {
        if ( ref($cmd_runner) eq 'CODE' ) {
            return $cmd_runner->( 'capture', \@cmd );
        }
        return Xeno::Util::capture_cmd(@cmd);
    }

    method run_cmd (@cmd) {
        if ( ref($cmd_runner) eq 'CODE' ) {
            return $cmd_runner->( 'run', \@cmd );
        }
        return system(@cmd) == 0;
    }
    method supported_oses () { () }

    method supports_os ( $target_os = undef ) {
        my @allowed = $self->supported_oses;
        return true unless @allowed;
        my $check = norm_os_name( $target_os // $^O );
        return ( grep { $_ eq $check } @allowed ) ? true : false;
    }

    method trim_text ($s) {
        return undef unless defined $s;
        $s =~ s/\A\s+|\s+\z//gr;
    }

    method sudo_prefix () {
        return $> == 0 ? () : ( $self->find_bin('sudo') // () );
    }

    method find_tool (@names) {
        for my $name (@names) {
            my $bin = $self->find_bin($name);
            return $bin if defined $bin;
        }
        return undef;
    }

    method normalize_version ($raw) {
        require Xeno::Version;
        return undef unless defined $raw && $raw =~ /\S/;
        return Xeno::Version->normalize_distro($raw) // $raw;
    }

    method normalize_abi ( $abi = undef ) {
        require Xeno::ABI;
        return Xeno::ABI->host_abi unless defined $abi;
        return $abi if $abi isa Xeno::ABI;
        return Xeno::ABI->parse($abi);
    }

    method select_best_version ( $spec, @candidates ) {
        require Xeno::Version;
        my @compat;
        for my $v (@candidates) {
            next unless defined $v && $v =~ /\S/;
            my $ok = false;
            try { $ok = !$spec->has_version || $spec->matches_version("$v") } catch ($e) {
                $ok = false;
            };
            push @compat, "$v" if $ok;
        }
        return undef unless @compat;
        if ( !$spec->has_version ) {
            my @stable = grep {
                my $p = eval { Xeno::Version->parse($_) };
                defined($p) && !$p->is_prerelease;
            } @compat;
            @compat = @stable if @stable;
        }
        my ($best) = sort {
            ( eval { Xeno::Version::compare( $b, $a ) } // 0 )
        } @compat;
        return $best;
    }

    method system_receipt ( $name, $version, %fields ) {
        require Xeno::ABI;
        require Xeno::Receipt;
        my $kind = $fields{kind}       // 'library';
        my $abi  = delete $fields{abi} // Xeno::ABI->host_abi;
        my %args = (
            abi_key => $abi->abi_key($kind),
            %fields,
            name     => $name,
            version  => $version,
            kind     => $kind,
            source   => 'system',
            provider => $self->id
        );
        return Xeno::Receipt->new(%args);
    }

    method install_staged (%args) {
        require Xeno::ABI;
        require Xeno::Receipt;
        my $name      = $args{name}      // die "install_staged requires 'name'\n";
        my $version   = $args{version}   // '0.0.0';
        my $kind      = $args{kind}      // 'library';
        my $abi       = $args{abi}       // Xeno::ABI->host_abi;
        my $provider  = $args{provider}  // $self->id;
        my $options   = $args{options}   // {};
        my $xeno_hash = $args{xeno_hash} // "provider:$provider";
        my $builder   = $args{builder}   // die "install_staged requires a 'builder' callback\n";
        my $digest    = $self->store->compute_digest(
            name      => $name,
            version   => $version,
            kind      => $kind,
            xeno_hash => $xeno_hash,
            abi       => $abi,
            options   => $options
        );
        my $slot = $self->store->slot_dir( name => $name, version => $version, abi_key => $abi->abi_key($kind), digest => $digest );
        return $self->store->load_receipt($slot) if $self->store->has_slot($slot);
        my $work   = $self->store->prepare_work($digest);
        my $stage  = $work->{stage};
        my $fields = $builder->($work);
        die "install_staged builder must return a HASH ref\n" unless ref($fields) eq 'HASH';
        my $receipt = Xeno::Receipt->new(
            name      => $name,
            version   => $version,
            kind      => $kind,
            source    => 'sandbox',
            provider  => $provider,
            abi_key   => $abi->abi_key($kind),
            digest    => $digest,
            prefix    => $stage,
            xeno_hash => $xeno_hash,
            options   => $options,
            ( defined $args{description} ? ( description => $args{description} ) : () ),
            ( defined $args{homepage}    ? ( homepage    => $args{homepage} ) : () ), ( defined $args{license} ? ( license => $args{license} ) : () ),
            ( ref( $args{authors} ) eq 'ARRAY' ? ( authors  => $args{authors} )  : () ),
            ( ref( $args{metadata} ) eq 'HASH' ? ( metadata => $args{metadata} ) : () ), %$fields
        );
        return $self->store->promote( $stage, $receipt );
    }
};
#
1;
