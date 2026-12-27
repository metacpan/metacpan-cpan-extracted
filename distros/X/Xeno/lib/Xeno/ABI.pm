use v5.40;
use experimental qw[class builtin];
#
class Xeno::ABI v0.0.3 {
    use Config;
    use overload
        '""' => sub ( $self, @ ) { $self->abi_key },
    fallback => true;
    #
    field $os         : param : reader;
    field $arch       : param : reader;
    field $libc       : param : reader = undef;
    field $cxx_stdlib : param : reader = undef;
    field $linkage    : param : reader = 'shared';
    field $compiler   : param : reader = undef;
    field $sysroot    : param : reader = undef;
    field $is_termux  : param : reader = false;
    #
    my %VALID_OS = map { $_ => true } qw[
        linux windows macosx iphoneos watchos appletvos
        android freebsd openbsd netbsd dragonfly wasm
        solaris illumos haiku cygwin msys aix hurd
    ];
    my %VALID_ARCH = map { $_ => true } qw[
        x64 x86 a64 a32 r64 r32 w32 w64
        sparc64 ppc64 ppc64le s390x
    ];
    my %VALID_LINKAGE = map { $_ => true } qw[shared static];
    #
    my sub normalize_os ($raw) {
        die "ABI 'os' must be a non-empty string\n" unless defined $raw && $raw =~ /\S/;
        my $s = lc trim($raw);
        return 'macosx'   if $s =~ /\A(?:darwin|macos|macosx|osx)\z/;
        return 'iphoneos' if $s =~ /\A(?:ios|iphoneos)\z/;
        return 'windows'  if $s =~ /\A(?:mswin32|windows|win32|win64|win|mingw)\z/;
        return 'android'  if $s =~ /\A(?:android|termux)\z/;
        return 'solaris'  if $s eq 'sunos' || $s eq 'solaris';
        return 'illumos'  if $s =~ /\A(?:illumos|omnios|openindiana|smartos)\z/;
        return 'hurd'     if $s eq 'gnu' || $s eq 'hurd';
        return $s;
    }
    my sub normalize_arch ($raw) {
        die "ABI 'arch' must be a non-empty string\n" unless defined $raw && $raw =~ /\S/;
        my $s = lc trim($raw);
        return 'x64'     if $s =~ /\A(?:x64|x86_64|amd64)\z/;
        return 'x86'     if $s =~ /\A(?:x86|i[3-6]86|bepc)\z/;
        return 'a64'     if $s =~ /\A(?:a64|arm64|aarch64|arm64-v8a|arm64e)\z/;
        return 'a32'     if $s =~ /\A(?:a32|arm|armv7|armv7l|armv7s|armv7-a|armv8l|armeabi|armeabi-v7a)\z/;
        return 'r64'     if $s =~ /\A(?:r64|riscv64)\z/;
        return 'r32'     if $s =~ /\A(?:r32|riscv32)\z/;
        return 'w32'     if $s =~ /\A(?:w32|wasm32)\z/;
        return 'w64'     if $s =~ /\A(?:w64|wasm64)\z/;
        return 'sparc64' if $s =~ /\A(?:sparc64|sparcv9|sun4[uv]?)\z/;
        return 'ppc64le' if $s =~ /\A(?:ppc64le|powerpc64le)\z/;
        return 'ppc64'   if $s =~ /\A(?:ppc64|powerpc64)\z/;
        return 's390x'   if $s eq 's390x';
        return $s;
    }
    my sub default_libc ($os_name) {
        return 'gnu'        if $os_name eq 'linux' || $os_name eq 'hurd';
        return 'msvc'       if $os_name eq 'windows';
        return 'apple'      if $os_name =~ /\A(?:macosx|iphoneos|watchos|appletvos)\z/;
        return 'bionic'     if $os_name eq 'android';
        return 'bsd'        if $os_name =~ /\A(?:freebsd|openbsd|netbsd|dragonfly)\z/;
        return 'emscripten' if $os_name eq 'wasm';
        return $os_name     if $os_name =~ /\A(?:solaris|illumos|haiku|cygwin|msys|aix)\z/;
        return 'unknown';
    }
    my sub normalize_libc ( $raw, $os_name ) {
        return default_libc($os_name) unless defined $raw && $raw =~ /\S/;
        my $s = lc trim($raw);
        return 'gnu'    if $s eq 'glibc' || $s eq 'gnu';
        return 'apple'  if $s =~ /\A(?:apple|darwin|libsystem)\z/;
        return 'bionic' if $s =~ /\A(?:bionic|android)\z/;
        return 'msvcrt' if $s eq 'mingw' || $s eq 'msvcrt';
        return $s;
    }
    my sub default_cxx ( $os_name, $libc_name ) {
        return 'msvc'      if $os_name eq 'windows' && $libc_name eq 'msvc';
        return 'libstdcxx' if $os_name eq 'windows';
        return 'libcxx'    if $os_name =~ /\A(?:macosx|iphoneos|watchos|appletvos|android|freebsd|openbsd|wasm)\z/;
        return 'libstdcxx';
    }
    my sub normalize_cxx ( $raw, $os_name, $libc_name ) {
        return default_cxx( $os_name, $libc_name ) unless defined $raw && $raw =~ /\S/;
        my $s = lc trim($raw);
        return 'libstdcxx' if $s =~ /\A(?:libstdcxx|libstdc\+\+|stdcxx|gnu)\z/;
        return 'libcxx'    if $s =~ /\A(?:libcxx|libc\+\+|cxx|llvm)\z/;
        return 'msvc'      if $s =~ /\A(?:msvc|msvcstl)\z/;
        return 'none'      if $s eq 'none' || $s eq 'c';
        return $s;
    }
    my sub normalize_linkage ($raw) {
        return 'shared' unless defined $raw && $raw =~ /\S/;
        my $s = lc trim($raw);
        return 'shared' if $s =~ /\A(?:shared|dynamic|dll|so|dylib)\z/;
        return 'static' if $s =~ /\A(?:static|archive|a|lib)\z/;
        return $s;
    }
    my sub detect_arch_from_string ( $str, $ptrsize = 8 ) {
        return undef unless defined $str && $str ne '';
        return 'x64'                             if $str =~ /(?:x86_64|amd64|\bx64\b|MSWin32-x64)/i;
        return 'a64'                             if $str =~ /(?:aarch64|arm64)/i;
        return 'r64'                             if $str =~ /riscv64/i;
        return 'r32'                             if $str =~ /riscv32/i;
        return 'ppc64le'                         if $str =~ /(?:ppc64le|powerpc64le)/i;
        return 'ppc64'                           if $str =~ /(?:ppc64|powerpc64)/i;
        return 's390x'                           if $str =~ /s390x/i;
        return 'sparc64'                         if $str =~ /(?:sparc64|sparcv9|\bsun4\b)/i;
        return ( $ptrsize == 8 ? 'x64' : 'x86' ) if $str =~ /\bi86pc\b/i;
        return 'x86'                             if $str =~ /(?:i[3-6]86|MSWin32-x86|\bx86\b|\bBePC\b)/i;
        return 'a32'                             if $str =~ /(?:armv7|armeabi|arm-)/i;
        return 'w32'                             if $str =~ /wasm32/i;
        return 'w64'                             if $str =~ /wasm64/i;
        return undef;
    }
    my sub detect_unix_info () {
        my ( $version, $machine );
        try {
            require POSIX;
            my ( undef, undef, undef, $v, $m ) = POSIX::uname();
            $version = $v;
            $machine = $m;
            1;
        }
        catch ($e) { };
        return ( $machine, $version );
    }
    my sub detect_termux_env () {
        return true if defined $ENV{TERMUX_VERSION} && $ENV{TERMUX_VERSION} ne '';
        return true if defined $ENV{PREFIX}         && $ENV{PREFIX} =~ m{com\.termux};
        return false;
    }
    ADJUST {
        my $raw_os = $os;
        $os = normalize_os($raw_os);
        die "Unsupported ABI os '$raw_os'\n" unless $VALID_OS{$os};
        my $raw_arch = $arch;
        $arch = normalize_arch($raw_arch);
        die "Unsupported ABI arch '$raw_arch'\n" unless $VALID_ARCH{$arch};

        # Hint Windows MinGW CRT when created with os => 'mingw'
        $libc       = 'ucrt' if !defined $libc && defined $raw_os && lc( trim($raw_os) ) eq 'mingw';
        $libc       = normalize_libc( $libc, $os );
        $cxx_stdlib = normalize_cxx( $cxx_stdlib, $os, $libc );
        $linkage    = normalize_linkage($linkage);
        die "Invalid ABI linkage '$linkage' (expected 'shared' or 'static')\n" unless $VALID_LINKAGE{$linkage};
        $is_termux = $is_termux ? true : false;
        $compiler  = lc trim($compiler) if defined $compiler && $compiler =~ /\S/;
        $sysroot   = trim($sysroot)     if defined $sysroot  && $sysroot  =~ /\S/;
    }

    sub parse ( $class, $str, %overrides ) {
        die "ABI string must be non-empty\n" unless defined $str && $str =~ /\S/;
        my $s     = trim($str);
        my @parts = split /-/, $s;
        die "Invalid ABI string '$str' (expected <os>-<arch>[-<libc>[-<cxx_stdlib>[-<linkage>]]])\n" if @parts < 2 || @parts > 5;
        my %args = ( os => $parts[0], arch => $parts[1] );
        $args{libc}       = $parts[2] if @parts >= 3;
        $args{cxx_stdlib} = $parts[3] if @parts >= 4;
        $args{linkage}    = $parts[4] if @parts >= 5;

        for my ( $k, $v )(%overrides) {
            $args{$k} = $v if defined $v;
        }
        return $class->new(%args);
    }

    sub perl_abi ( $class, %overrides ) {
        my %cfg       = %Config::Config;
        my $archname  = $cfg{archname} // '';
        my $osname    = $cfg{osname}   // $^O;
        my $ptrsize   = $cfg{ptrsize}  // 8;
        my $is_termux = detect_termux_env();
        my $os = ( $osname eq 'android' || ( $osname eq 'linux' && ( $archname =~ /android/i || $is_termux ) ) ) ? 'android' : normalize_os($osname);
        my ( $unix_machine, $unix_ver ) = $os ne 'windows' ? detect_unix_info() : ( undef, undef );
        if ( $os eq 'solaris' && defined $unix_ver && $unix_ver =~ /\b(?:illumos|omnios|openindiana|smartos)\b/i ) {
            $os = 'illumos';
        }
        my $arch;
        if ( $os eq 'macosx' && ( $cfg{ccflags} // '' ) =~ /-arch\s+(\S+)/ ) {
            $arch = detect_arch_from_string( $1, $ptrsize );
        }
        $arch //= detect_arch_from_string( $archname, $ptrsize );
        if ( !defined $arch && $os eq 'windows' ) {
            $arch = detect_arch_from_string( $ENV{PROCESSOR_ARCHITEW6432} // $ENV{PROCESSOR_ARCHITECTURE} // '', $ptrsize );
        }
        if ( !defined $arch && defined $unix_machine ) {
            $arch = detect_arch_from_string( $unix_machine, $ptrsize );
        }
        $arch //= ( $ptrsize == 8 ? 'x64' : 'x86' );
        my ( $libc, $cxx, $cc );
        if ( $os eq 'windows' ) {
            my $cc_bin = $cfg{cc} // $cfg{ccname} // '';
            if ( $cc_bin =~ /\bcl(?:\.exe)?\b/i ) {
                $libc = 'msvc';
                $cxx  = 'msvc';
                $cc   = 'msvc';
            }
            else {
                my $probe = join ' ', grep {defined} @cfg{qw[libs libc archname ccflags]};
                $libc = ( $probe =~ /ucrt/i ) ? 'ucrt'   : 'msvcrt';
                $cxx  = $cc_bin =~ /clang/i   ? 'libcxx' : 'libstdcxx';
                $cc   = $cc_bin =~ /clang/i   ? 'clang'  : 'gcc';
            }
        }
        elsif ( $os eq 'linux' ) {
            my $probe        = join ' ', grep {defined} @cfg{qw[libc archname]};
            my @musl_loaders = glob('/lib/ld-musl-*.so*');
            my @gnu_loaders  = ( glob('/lib/ld-linux*.so*'), glob('/lib64/ld-linux*.so*'), glob('/lib/*/ld-linux*.so*') );
            my $is_musl      = ( $probe =~ /musl/i ) ? true : false;
            if ( !$is_musl && @musl_loaders ) {
                if ( !@gnu_loaders ) {
                    $is_musl = true;
                }
                else {
                    my ( $ldd_out, $ldd_rc ) = Xeno::Util::capture_cmd( 'ldd', $^X );
                    $is_musl = ( $ldd_rc == 0 && $ldd_out =~ /ld-musl/i ) ? true : false;
                }
            }
            $libc = $is_musl                       ? 'musl'  : 'gnu';
            $cc   = ( $cfg{cc} // '' ) =~ /clang/i ? 'clang' : 'gcc';
        }
        elsif ( $os eq 'android' ) {
            $libc = 'bionic';
            $cxx  = 'libcxx';
            $cc   = 'clang';
        }
        my %args = ( os => $os, arch => $arch, is_termux => ( $os eq 'android' && $is_termux ) ? true : false );
        $args{libc}       = $libc if defined $libc;
        $args{cxx_stdlib} = $cxx  if defined $cxx;
        $args{compiler}   = $cc   if defined $cc;
        for my ( $k, $v )(%overrides) {
            $args{$k} = $v if defined $v;
        }
        return $class->new(%args);
    }

    sub host_abi ( $class, %overrides ) {
        my $base;
        if ( defined $ENV{XENO_ABI} && $ENV{XENO_ABI} =~ /\S/ ) {
            $base = $class->parse( $ENV{XENO_ABI} );
        }
        else {
            my $perl = $class->perl_abi();
            if ( $perl->os eq 'windows' ) {
                my $msys = uc( $ENV{MSYSTEM} // '' );
                if ( $msys =~ /\A(?:UCRT64|MINGW64|MINGW32|CLANG64|CLANG32|CLANGARM64)\z/ ) {
                    my $crt  = ( $msys eq 'MINGW64' || $msys eq 'MINGW32' ) ? 'msvcrt' : 'ucrt';
                    my $cxx  = $msys =~ /\ACLANG/                           ? 'libcxx' : 'libstdcxx';
                    my $arch = $msys =~ /32\z/                              ? 'x86'    : $msys eq 'CLANGARM64' ? 'a64' : $perl->arch;
                    my $cc   = $msys =~ /\ACLANG/                           ? 'clang'  : 'gcc';
                    $base = $class->new( os => 'windows', arch => $arch, libc => $crt, cxx_stdlib => $cxx, compiler => $cc );
                }
                elsif ( $msys eq 'MSYS' ) {
                    $base = $class->new( os => 'msys', arch => $perl->arch );
                }
                elsif ( $perl->libc eq 'msvc' || defined( $ENV{VCToolsInstallDir} ) || defined( $ENV{VCINSTALLDIR} ) ) {
                    $base = $class->new( os => 'windows', arch => $perl->arch, libc => 'msvc', cxx_stdlib => 'msvc', compiler => 'msvc' );
                }
                else {
                    # Respect Strawberry/MinGW Perl ABI when MSVC environment is not active
                    $base = $perl;
                }
            }
            else {
                $base = $perl;
            }
        }
        return %overrides ? $base->with(%overrides) : $base;
    }

    sub from_target ( $class, %opts ) {
        my $base = $opts{base} // ( defined $opts{abi} ? $class->parse( $opts{abi} ) : $class->host_abi() );
        my %changes;
        my $raw_os = $opts{os} // $opts{plat};
        if ( defined $raw_os ) {
            $changes{os} = $raw_os;

            # Clear host-specific libc/cxx/termux defaults when switching OS unless explicitly overridden
            $changes{libc}       = $opts{libc};
            $changes{cxx_stdlib} = $opts{cxx_stdlib};
            $changes{is_termux}  = ( normalize_os($raw_os) eq 'android' && lc( trim($raw_os) ) eq 'termux' ) ? true : false;
        }
        $changes{arch}       = $opts{arch}       if defined $opts{arch};
        $changes{libc}       = $opts{libc}       if defined $opts{libc};
        $changes{cxx_stdlib} = $opts{cxx_stdlib} if defined $opts{cxx_stdlib};
        $changes{compiler}   = $opts{compiler}   if defined $opts{compiler};
        $changes{sysroot}    = $opts{sysroot}    if defined $opts{sysroot};
        if ( defined $opts{linkage} ) {
            $changes{linkage} = $opts{linkage};
        }
        elsif ( $opts{static} ) {
            $changes{linkage} = 'static';
        }
        elsif ( defined $opts{shared} ) {
            $changes{linkage} = $opts{shared} ? 'shared' : 'static';
        }
        return %changes ? $base->with(%changes) : $base;
    }

    method with (%overrides) {
        return __CLASS__->new(
            os         => exists $overrides{os}         ? $overrides{os}         : $os,
            arch       => exists $overrides{arch}       ? $overrides{arch}       : $arch,
            libc       => exists $overrides{libc}       ? $overrides{libc}       : $libc,
            cxx_stdlib => exists $overrides{cxx_stdlib} ? $overrides{cxx_stdlib} : $cxx_stdlib,
            linkage    => exists $overrides{linkage}    ? $overrides{linkage}    : $linkage,
            compiler   => exists $overrides{compiler}   ? $overrides{compiler}   : $compiler,
            sysroot    => exists $overrides{sysroot}    ? $overrides{sysroot}    : $sysroot,
            is_termux  => exists $overrides{is_termux}  ? $overrides{is_termux}  : $is_termux
        );
    }

    method abi_key ( $kind = 'library' ) {
        my $k = lc( $kind // 'library' );
        return 'noarch'          if $k eq 'header_only' || $k eq 'meta';
        return "$os-$arch-$libc" if $k eq 'binary'      || $k eq 'toolchain';
        return "$os-$arch-$libc-$cxx_stdlib-$linkage";
    }
    method is_windows () { $os eq 'windows' }
    method is_apple ()   { $os =~ /\A(?:macosx|iphoneos|watchos|appletvos)\z/ }
    method is_bsd ()     { $os =~ /\A(?:freebsd|openbsd|netbsd|dragonfly)\z/ }
    method is_posix ()   { $os ne 'windows' && $os ne 'wasm' }
    method is_mingw ()   { $os eq 'windows' && ( $libc eq 'ucrt' || $libc eq 'msvcrt' ) }
    method is_shared ()  { $linkage eq 'shared' }
    method is_static ()  { $linkage eq 'static' }
    method is_sunos ()   { $os eq 'solaris' || $os eq 'illumos' }

    method is_plat (@plats) {
        for my $p (@plats) {
            next unless defined $p && $p ne '';
            my $lp = lc trim($p);
            if ( $lp eq 'bsd' )                    { return true if $self->is_bsd;                    next; }
            if ( $lp eq 'apple' )                  { return true if $self->is_apple;                  next; }
            if ( $lp eq 'posix' || $lp eq 'unix' ) { return true if $self->is_posix;                  next; }
            if ( $lp eq 'mingw' )                  { return true if $self->is_mingw;                  next; }
            if ( $lp eq 'msys' )                   { return true if $os eq 'msys' || $self->is_mingw; next; }
            if ( $lp eq 'termux' )                 { return true if $is_termux;                       next; }
            if ( $lp eq 'sunos' )                  { return true if $self->is_sunos;                  next; }
            return true if normalize_os($lp) eq $os;
        }
        return false;
    }

    method is_arch (@archs) {
        for my $a (@archs) {
            next unless defined $a && $a ne '';
            return true if normalize_arch($a) eq $arch;
        }
        return false;
    }

    method is_cross ( $host = undef ) {
        $host //= __CLASS__->host_abi();
        return true if $os ne $host->os;
        return true if $arch ne $host->arch;
        return true if ( $os eq 'linux' || $os eq 'windows' ) && $libc ne $host->libc;
        return false;
    }

    method equals ($other) {
        return false unless $other isa Xeno::ABI;
        return $self->abi_key eq $other->abi_key && ( $sysroot // '' ) eq ( $other->sysroot // '' );
    }

    # Ecosystem & build-tool adapters
    method gnu_triple () {
        my %gnu_arch = (
            x64 => 'x86_64',
            x86 => 'i686',
            a64 => 'aarch64',
            a32 => 'armv7a',
            r64 => 'riscv64',
            r32 => 'riscv32',
            w32 => 'wasm32',
            w64 => 'wasm64'
        );
        my $ga = $gnu_arch{$arch} // $arch;
        return "$ga-pc-linux-$libc"  if $os eq 'linux';
        return "$ga-linux-android"   if $os eq 'android';
        return "$ga-apple-darwin"    if $os eq 'macosx';
        return "$ga-apple-ios"       if $os eq 'iphoneos';
        return "$ga-pc-windows-msvc" if $os eq 'windows' && $libc eq 'msvc';
        return "$ga-w64-mingw32"     if $os eq 'windows';
        return "$ga-unknown-$os"     if $self->is_bsd || $os eq 'haiku';
        return "$ga-pc-cygwin"       if $os eq 'cygwin';
        return "$ga-pc-msys"         if $os eq 'msys';
        return "$ga-pc-solaris2.11"  if $os eq 'solaris';
        return "$ga-pc-illumos"      if $os eq 'illumos';
        return "$ga-ibm-aix"         if $os eq 'aix';
        return "$ga-pc-gnu"          if $os eq 'hurd';
        return "$ga-unknown-$libc"   if $os eq 'wasm';
        return "$ga-unknown-$os";
    }

    method cmake_system_name () {
        state %map = (
            linux     => 'Linux',
            windows   => 'Windows',
            macosx    => 'Darwin',
            iphoneos  => 'iOS',
            watchos   => 'watchOS',
            appletvos => 'tvOS',
            android   => 'Android',
            freebsd   => 'FreeBSD',
            openbsd   => 'OpenBSD',
            netbsd    => 'NetBSD',
            dragonfly => 'DragonFly',
            solaris   => 'SunOS',
            illumos   => 'SunOS',
            haiku     => 'Haiku',
            cygwin    => 'CYGWIN',
            msys      => 'MSYS',
            aix       => 'AIX',
            hurd      => 'GNU',
            wasm      => 'Emscripten'
        );
        return $map{$os} // ucfirst($os);
    }

    method cmake_arch () {
        if ( $os eq 'windows' && $libc eq 'msvc' ) {
            return 'x64'   if $arch eq 'x64';
            return 'Win32' if $arch eq 'x86';
            return 'ARM64' if $arch eq 'a64';
            return 'ARM'   if $arch eq 'a32';
        }
        return 'x86_64'  if $arch eq 'x64';
        return 'arm64'   if $arch eq 'a64';
        return 'riscv64' if $arch eq 'r64';
        return 'i386'    if $arch eq 'x86';
        return $arch;
    }

    method xrepo_plat () {
        return 'mingw' if $self->is_mingw;
        return $os;
    }

    method xrepo_arch () {
        if ( $os eq 'android' ) {
            return 'arm64-v8a'   if $arch eq 'a64';
            return 'armeabi-v7a' if $arch eq 'a32';
        }
        return 'x64'     if $arch eq 'x64' && $os eq 'windows' && !$self->is_mingw;
        return 'x86_64'  if $arch eq 'x64';
        return 'i386'    if $arch eq 'x86' && $os ne 'windows';
        return 'arm64'   if $arch eq 'a64';
        return 'armv7'   if $arch eq 'a32';
        return 'riscv64' if $arch eq 'r64';
        return 'wasm32'  if $arch eq 'w32';
        return 'wasm64'  if $arch eq 'w64';
        return $arch;
    }

    method vcpkg_triplet () {
        my $va   = $arch eq 'x64'  ? 'x64' : $arch eq 'a64'    ? 'arm64' : $arch eq 'a32'  ? 'arm' : $arch eq 'r64' ? 'riscv64' : $arch;
        my $vo   = $os eq 'macosx' ? 'osx' : $os eq 'iphoneos' ? 'ios'   : $self->is_mingw ? 'mingw-dynamic' : $os;
        my $base = "$va-$vo";
        $base .= '-static' if $linkage eq 'static' && !$self->is_mingw;
        return $base;
    }

    method termux_prefix () {
        return undef unless $is_termux;
        return $ENV{PREFIX} // '/data/data/com.termux/files/usr';
    }

    method to_hash () {
        return {
            abi_key    => $self->abi_key,
            os         => $os,
            arch       => $arch,
            libc       => $libc,
            cxx_stdlib => $cxx_stdlib,
            linkage    => $linkage,
            compiler   => $compiler,
            sysroot    => $sysroot,
            is_termux  => $is_termux        # Don't forget this time around...
        };
    }
};
#
1;
