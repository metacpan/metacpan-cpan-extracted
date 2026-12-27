package Raylib v0.0.1 {
    use v5.40;
    use base 'Exporter';
    use Affix  qw[:all];
    use Xeno   qw[receipt activate_env];
    use Carp   qw[croak confess];
    use Config qw[%Config];

=encoding utf-8

=head1 NAME

Raylib - Perl wrapper for raylib, the simple and easy-to-use game library

=head1 SYNOPSIS

    use v5.40;
    use Raylib qw[:all];
    use constant {
        WIDTH  => 800,
        HEIGHT => 450,
        RADIUS => 28,
        BG     => { r => 24,  g => 24,  b => 36,  a => 255 },
        BALL   => { r => 230, g => 80,  b => 120, a => 255 },
        TEXT   => { r => 230, g => 230, b => 240, a => 255 }
    };
    InitWindow( WIDTH, HEIGHT, 'Xeno + Affix + raylib' );
    SetTargetFPS(60);
    my ( $x, $y ) = ( WIDTH / 2, HEIGHT / 2 );
    my ( $vx, $vy ) = ( 260, 190 );

    while ( !WindowShouldClose() ) {
        my $dt = GetFrameTime();
        $x += $vx * $dt;
        $y += $vy * $dt;
        $vx = -$vx if $x - RADIUS <= 0 || $x + RADIUS >= WIDTH;
        $vy = -$vy if $y - RADIUS <= 0 || $y + RADIUS >= HEIGHT;
        BeginDrawing();
        ClearBackground(BG);
        DrawCircle( int($x), int($y), RADIUS, BALL );
        DrawText( 'Press ESC or close window to quit', 20, HEIGHT - 36, 20, TEXT );
        DrawFPS( 20, 20 );
        EndDrawing();
    }
    CloseWindow();

=head1 DESCRIPTION

C<Raylib> brings window management, input handling, 2D shapes, textures, text rendering, 3D models, audio,
vector/matrix math, camera helpers, and low-level C<rlgl> to Perl. I've been porting examples which you may find in the
L<project's repo|https://github.com/FakeGamerPerl/Raylib.pm/tree/main/eg>. There are too many to include with the dist.

Anyway...

Write games!

=head2 Export Tags

=over

=item C<:all>

Imports everything.

=item C<:types>

Struct typedefs, aliases, enums, and callback typedefs.

=item C<:colors>

Named color constants.

=item C<:core>, C<:shapes>, C<:textures>, C<:text>, C<:models>, C<:audio>, C<:math>, C<:rlgl>, C<:rcamera>

raylib module groups.

=back

=cut

    our ( %EXPORT_TAGS, @EXPORT_OK );

    sub import ( $pkg, @wants ) {
        if ( grep { !/\A:/ } @wants ) {
            _all();
        }
        else {
            _types();
            no strict 'refs';
            for my $tag (@wants) {
                my $init = $tag =~ s{\A:}{_}r;
                next      if $init eq '_types';
                $init->() if exists &{$init};
            }
        }
        my %seen;
        @EXPORT_OK = sort grep { !$seen{$_}++ } map {@$_} values %EXPORT_TAGS;
        $EXPORT_TAGS{all} = [@EXPORT_OK];
        __PACKAGE__->export_to_level( 1, $pkg, @wants );
    }
    my %_manual_binding = map { $_ => 1 } qw(
        LoadVrStereoConfig BeginVrStereoMode UnloadVrStereoConfig
        LoadAutomationEventList UnloadAutomationEventList ExportAutomationEventList
        SetAutomationEventList PlayAutomationEvent
    );

    # Affix returns by-value structs as live views onto a reusable return
    # buffer. Storing two such results in a Perl array/hash would make both
    # entries alias the last result. Copy the aggregate shell, but leave any
    # pointer objects (Image.data, Wave.data, ...) alone: those must stay
    # backed by their original C memory.
    sub _plain_copy ( $value, $root = 1 ) {

        # Nested pointer-backed aggregates from Affix are live views onto C
        # memory (Model.meshes, Model.materials, Font.glyphs, ...). Their magic
        # is what lets push_struct() recover the original address. Copying the
        # aggregate shell would turn them into plain Perl hashes and cause the
        # C side to receive a copy instead of the original pointer.
        return $value                                                        if !$root && Affix::is_pin($value);
        return { map { $_ => _plain_copy( $value->{$_}, 0 ) } keys %$value } if ref($value) eq 'HASH';
        return [ map { _plain_copy( $_, 0 ) } @$value ]                      if ref($value) eq 'ARRAY';
        return $value;
    }

    sub _copy_struct_results ($name) {
        no strict 'refs';
        no warnings 'redefine';
        my $original = \&{$name};
        *{$name} = sub {
            my $result = $original->(@_);
            return ref($result) eq 'HASH' ? _plain_copy($result) : $result;
        };
    }

    sub _affix_and_export ( $name, $args, $ret ) {
        my ($n) = ref $name ? @$name : $name;
        if ( $_manual_binding{$n} ) {
            push @{ $EXPORT_TAGS{ [ caller(1) ]->[3] =~ s/^.+?_//r } }, $n;
            return;
        }
        confess "Failed to affix $n" unless affix( _raylib_lib_path(), $name, $args, $ret );
        _copy_struct_results($n);
        push @{ $EXPORT_TAGS{ [ caller(1) ]->[3] =~ s/^.+?_//r } }, $n;
    }

    sub _try_affix_and_export ( $name, $args, $ret ) {
        my $ok = eval {
            local $SIG{__WARN__} = sub {
                my $message = shift;
                warn $message if $ENV{RAYLIB_DEBUG} || $message !~ /Failed to locate symbol/;
            };
            affix( _raylib_lib_path(), $name, $args, $ret );
            1;
        };
        if ($ok) {
            _copy_struct_results($name);
            push @{ $EXPORT_TAGS{ [ caller(1) ]->[3] =~ s/^.+?_//r } }, $name;
        }
        else { warn "Raylib: $name unavailable: $@" if $ENV{RAYLIB_DEBUG}; }
    }

    sub _func_and_export ( $name, $sub ) {
        no strict 'refs';
        *{$name} = $sub;
        push @{ $EXPORT_TAGS{ [ caller(1) ]->[3] =~ s/^.+?_//r } }, $name;
    }

    sub _typedef_and_export ( $name, $type //= () ) {
        no strict 'refs';
        defined $type ? typedef( $name, $type ) : typedef($name);
        push @{ $EXPORT_TAGS{ [ caller(1) ]->[3] =~ s/^.+?_//r } }, $name;
    }

    sub _enum_and_export ( $name, $values ) {
        no strict 'refs';
        typedef $name, Enum [@$values];
        push @{ $EXPORT_TAGS{ [ caller(1) ]->[3] =~ s/^.+?_//r } }, $name;
        push @{ $EXPORT_TAGS{ [ caller(1) ]->[3] =~ s/^.+?_//r } }, map { ref $_ ? $_->[0] : $_ } @$values;
    }

    sub _camera3d_ptr ($camera) {
        if ( Affix::is_pin($camera) ) { return $camera }
        my $ptr = Affix::malloc( Affix::sizeof( Camera3D() ) );
        my $c   = Affix::cast( $ptr, Camera3D() );
        $c->{position}   = $camera->{position};
        $c->{target}     = $camera->{target};
        $c->{up}         = $camera->{up};
        $c->{fovy}       = $camera->{fovy};
        $c->{projection} = $camera->{projection};
        return $ptr;
    }

    sub _sync_camera3d ( $camera, $ptr ) {
        return $camera if Affix::is_pin($camera);
        my $c = Affix::cast( $ptr, Camera3D() );
        $camera->{position}   = { %{ Affix::snapshot( $c->{position} ) } };
        $camera->{target}     = { %{ Affix::snapshot( $c->{target} ) } };
        $camera->{up}         = { %{ Affix::snapshot( $c->{up} ) } };
        $camera->{fovy}       = $c->{fovy};
        $camera->{projection} = $c->{projection};
        return $camera;
    }

    sub UpdateCamera ( $camera, $mode ) {
        my $pinned = Affix::is_pin($camera);
        my $ptr    = $pinned ? $camera : _camera3d_ptr($camera);
        _UpdateCamera( $ptr, $mode );
        _sync_camera3d( $camera, $ptr );
        Affix::free($ptr) unless $pinned;
        return $camera;
    }

    sub UpdateCameraPro ( $camera, $movement, $rotation, $zoom ) {
        my $pinned = Affix::is_pin($camera);
        my $ptr    = $pinned ? $camera : _camera3d_ptr($camera);
        _UpdateCameraPro( $ptr, $movement, $rotation, $zoom );
        _sync_camera3d( $camera, $ptr );
        Affix::free($ptr) unless $pinned;
        return $camera;
    }
    no warnings 'redefine';

    # --- VR wrappers ---
    # Win64/x64 ABI can mishandle large structs through Affix value signatures. I'm working on it...
    sub _raylib_lib_path() {
        state $path;
        return $path if defined $path;
        my $r = receipt( 'raylib[+shared]', abi => Xeno->perl_abi );
        activate_env($r);
        #
        $path = $r->primary_shared_lib // ( grep {/\.(?:so(?:\.\d+)*|dylib|dll)\z/i} $r->ffi_libs )[0]
            // die "Could not locate raylib dynamic library in " . ( $r->prefix // 'store' ) . "\n";
        $path;
    }

    sub _vr_device_fields() {
        return
            qw(hResolution vResolution hScreenSize vScreenSize eyeToScreenDistance lensSeparationDistance interpupillaryDistance lensDistortionValues chromaAbCorrection);
    }

    sub _vr_config_fields() {
        return qw(projection viewOffset leftLensCenter rightLensCenter leftScreenCenter rightScreenCenter scale scaleIn);
    }

    sub _copy_struct_fields ( $dst, $src, @fields ) {
        for my $f (@fields) {
            next unless exists $src->{$f};
            $dst->{$f} = $src->{$f};
        }
    }

    sub LoadVrStereoConfig ($device) {
        my $dp_owned = !Affix::is_pin($device);
        my $dp       = $dp_owned ? Affix::malloc( Affix::sizeof( VrDeviceInfo() ) ) : $device;
        my $dc       = Affix::cast( $dp, VrDeviceInfo() );
        _copy_struct_fields( $dc, $device, _vr_device_fields() ) if $dp_owned;
        my $is_win64 = ( $Config{osname} eq 'MSWin32' && $Config{ptrsize} == 8 && $Config{archname} !~ /arm64/i );
        my $ret      = Affix::malloc( Affix::sizeof( VrStereoConfig() ) );
        my $ok       = 0;
        my $last_err;
        my $try_by_value = sub {
            my $cfg = eval {
                state $fn //= Affix::wrap( _raylib_lib_path(), 'LoadVrStereoConfig', [ VrDeviceInfo() ], VrStereoConfig() );
                $fn->($dc);
            };
            if ( defined $cfg && !$@ ) {
                _copy_struct_fields( Affix::cast( $ret, VrStereoConfig() ), $cfg, _vr_config_fields() );
                return 1;
            }
            $last_err = $@ if $@;
            return 0;
        };
        my $try_hidden_ptr = sub {
            my $ran = eval {
                state $fn //= Affix::wrap( _raylib_lib_path(), 'LoadVrStereoConfig', [ Affix::Pointer( [ VrStereoConfig() ] ), VrDeviceInfo() ],
                    Affix::Void() );
                $fn->( $ret, $dc );
                1;
            };
            return 1 if $ran;
            $last_err = $@ if $@;
            $ran      = eval {
                state $fn
                    //= Affix::wrap( _raylib_lib_path(), 'LoadVrStereoConfig',
                    [ Affix::Pointer( [ VrStereoConfig() ] ), Affix::Pointer( [ VrDeviceInfo() ] ) ],
                    Affix::Void() );
                $fn->( $ret, $dp );
                1;
            };
            return 1       if $ran;
            $last_err = $@ if $@;
            return 0;
        };
        if ($is_win64) {

            # Win64/Affix: by-value large struct returns can be unsafe. Prefer hidden-pointer forms.
            $ok = $try_hidden_ptr->() || $try_by_value->();
        }
        else {
            # SysV / ARM64: always use the real C by-value signature first.
            $ok = $try_by_value->() || $try_hidden_ptr->();
        }
        Affix::free($dp) if $dp_owned;
        if ( !$ok ) {
            Affix::free($ret);
            croak 'LoadVrStereoConfig failed' . ( defined $last_err && length $last_err ? ": $last_err" : '' );
        }
        my $out = Affix::cast( $ret, VrStereoConfig() );
        return {
            projection        => [ map { Affix::snapshot( $out->{projection}[$_] ) } 0, 1 ],
            viewOffset        => [ map { Affix::snapshot( $out->{viewOffset}[$_] ) } 0, 1 ],
            leftLensCenter    => [ 0 + $out->{leftLensCenter}[0],                       0 + $out->{leftLensCenter}[1] ],
            rightLensCenter   => [ 0 + $out->{rightLensCenter}[0],                      0 + $out->{rightLensCenter}[1] ],
            leftScreenCenter  => [ 0 + $out->{leftScreenCenter}[0],                     0 + $out->{leftScreenCenter}[1] ],
            rightScreenCenter => [ 0 + $out->{rightScreenCenter}[0],                    0 + $out->{rightScreenCenter}[1] ],
            scale             => [ 0 + $out->{scale}[0],                                0 + $out->{scale}[1] ],
            scaleIn           => [ 0 + $out->{scaleIn}[0],                              0 + $out->{scaleIn}[1] ],
            _ptr              => $ret
        };
    }

    sub BeginVrStereoMode ($config) {
        state $fn //= Affix::wrap( _raylib_lib_path(), 'BeginVrStereoMode', [ Affix::Pointer( [ VrStereoConfig() ] ) ], Affix::Void() );
        my $ptr = Affix::is_pin($config) ? $config : do {
            my $p = Affix::malloc( Affix::sizeof( VrStereoConfig() ) );
            my $c = Affix::cast( $p, VrStereoConfig() );
            _copy_struct_fields( $c, $config, _vr_config_fields() );
            $p;
        };
        $fn->($ptr);
        return;
    }

    sub UnloadVrStereoConfig ($config) {

        # raylib 6.0 logs "UnloadVrStereoConfig not implemented in rcore.c".
        # Calling through an ABI-mismatched signature can corrupt heap on Win64.
        return;
    }

    # --- Automation wrappers ---
    # raylib 6.0: by-value struct returns/args are ABI-sensitive through Affix on Win64.
    # Use explicit signatures against the DLL; keep a stable pinned copy for SetAutomationEventList.
    sub _automation_list_to_perl ($list_or_ptr) {
        my $c          = Affix::is_pin($list_or_ptr) ? Affix::cast( $list_or_ptr, AutomationEventList() ) : $list_or_ptr;
        my $count      = eval { int( $c->{count}    || 0 ) } || 0;
        my $cap        = eval { int( $c->{capacity} || 0 ) } || 0;
        my $events_ptr = eval { $c->{events} };
        my @events;
        if ( $count > 0 && $events_ptr ) {
            eval {
                my $arr = Affix::cast( $events_ptr, Affix::Array( [ AutomationEvent(), $count ] ) );
                for my $i ( 0 .. $count - 1 ) {
                    my $e = $arr->[$i];
                    push @events,
                        { frame => int( $e->{frame} || 0 ), type => int( $e->{type} || 0 ), params => [ map { int( $_ || 0 ) } @{ $e->{params} } ] };
                }
                1;
            } or @events = ();
        }
        my $ptr  = Affix::malloc( Affix::sizeof( AutomationEventList() ) );
        my $copy = Affix::cast( $ptr, AutomationEventList() );
        $copy->{capacity} = $cap;
        $copy->{count}    = $count;
        $copy->{events}   = $events_ptr;
        return { capacity => $cap, count => $count, events => \@events, _ptr => $ptr };
    }

    sub _refresh_automation_event_list ($list) {
        return $list unless ref($list) eq 'HASH' && $list->{_ptr};
        my $c          = Affix::cast( $list->{_ptr}, AutomationEventList() );
        my $count      = eval { int( $c->{count}    || 0 ) } || 0;
        my $cap        = eval { int( $c->{capacity} || 0 ) } || 0;
        my $events_ptr = eval { $c->{events} };
        my @events;
        if ( $count > 0 && $events_ptr ) {
            eval {
                my $arr = Affix::cast( $events_ptr, Affix::Array( [ AutomationEvent(), $count ] ) );
                for my $i ( 0 .. $count - 1 ) {
                    my $e = $arr->[$i];
                    push @events,
                        { frame => int( $e->{frame} || 0 ), type => int( $e->{type} || 0 ), params => [ map { int( $_ || 0 ) } @{ $e->{params} } ] };
                }
                1;
            } or @events = ();
        }
        $list->{capacity} = $cap;
        $list->{count}    = $count;
        $list->{events}   = \@events;
        return $list;
    }

    sub _automation_list_struct ($list) {
        if ( ref($list) eq 'HASH' && $list->{_ptr} ) {
            return Affix::cast( $list->{_ptr}, AutomationEventList() );
        }
        if ( Affix::is_pin($list) ) {
            return eval { Affix::cast( $list, AutomationEventList() ) } || $list;
        }
        my $ptr = Affix::malloc( Affix::sizeof( AutomationEventList() ) );
        my $c   = Affix::cast( $ptr, AutomationEventList() );
        $c->{capacity} = ref($list) eq 'HASH' ? ( $list->{capacity} || 0 ) : 0;
        $c->{count}    = ref($list) eq 'HASH' ? ( $list->{count} || 0 )    : 0;
        $c->{events}   = ref($list) eq 'HASH' ? $list->{events}            : undef;
        return $c;
    }

    sub LoadAutomationEventList ($fileName) {

        # Try by-value return first (matches C API); fall back to hidden-pointer.
        my $list //= eval {
            state $fn = Affix::wrap( _raylib_lib_path(), 'LoadAutomationEventList', [ Affix::Pointer( [ Affix::Char() ] ) ], AutomationEventList() );
            $fn->( defined $fileName && length $fileName ? $fileName : undef );
        };
        if ( defined $list && !$@ ) {
            return _automation_list_to_perl($list);
        }
        state $fn_hp //= Affix::wrap(
            _raylib_lib_path(), 'LoadAutomationEventList',
            [ Affix::Pointer( [ AutomationEventList() ] ), Affix::Pointer( [ Affix::Char() ] ) ],
            Affix::Pointer( [ AutomationEventList() ] )
        );
        my $ret = Affix::malloc( Affix::sizeof( AutomationEventList() ) );
        $fn_hp->( $ret, defined $fileName && length $fileName ? $fileName : undef );
        return _automation_list_to_perl($ret);
    }

    sub UnloadAutomationEventList ($list) {
        my $ok = eval {
            state $fn //= Affix::wrap( _raylib_lib_path(), 'UnloadAutomationEventList', [ AutomationEventList() ], Affix::Void() );
            $fn->( _automation_list_struct($list) );
            1;
        };
        return if $ok;
        state $fn_p
            //= Affix::wrap( _raylib_lib_path(), 'UnloadAutomationEventList', [ Affix::Pointer( [ AutomationEventList() ] ) ], Affix::Void() );
        my $ptr = ref($list) eq 'HASH' && $list->{_ptr} ? $list->{_ptr} : $list;
        $fn_p->($ptr) if $ptr;
        return;
    }

    sub ExportAutomationEventList ( $list, $fileName ) {
        _refresh_automation_event_list($list) if ref($list) eq 'HASH';
        my $res = eval {
            state $fn
                //= Affix::wrap( _raylib_lib_path(), 'ExportAutomationEventList', [ AutomationEventList(), Affix::Pointer( [ Affix::Char() ] ) ],
                Affix::Bool() );
            $fn->( _automation_list_struct($list), $fileName );
        };
        return $res if !$@;
        state $fn_p
            //= Affix::wrap( _raylib_lib_path(), 'ExportAutomationEventList',
            [ Affix::Pointer( [ AutomationEventList() ] ), Affix::Pointer( [ Affix::Char() ] ) ],
            Affix::Bool() );
        my $ptr = ref($list) eq 'HASH' && $list->{_ptr} ? $list->{_ptr} : $list;
        return $fn_p->( $ptr, $fileName );
    }

    sub SetAutomationEventList ($list) {
        state $fn //= Affix::wrap( _raylib_lib_path(), 'SetAutomationEventList', [ Affix::Pointer( [ AutomationEventList() ] ) ], Affix::Void() );
        my $ptr;
        if ( ref($list) eq 'HASH' && $list->{_ptr} ) {
            $ptr = $list->{_ptr};
        }
        elsif ( Affix::is_pin($list) ) {
            $ptr = $list;
        }
        elsif ( ref($list) eq 'HASH' ) {
            $ptr = Affix::malloc( Affix::sizeof( AutomationEventList() ) );
            my $c = Affix::cast( $ptr, AutomationEventList() );
            $c->{capacity} = $list->{capacity} || 0;
            $c->{count}    = $list->{count}    || 0;
            $c->{events}   = $list->{events};
            $list->{_ptr}  = $ptr;
        }
        else {
            croak 'SetAutomationEventList expects an AutomationEventList hashref or pointer';
        }
        $fn->($ptr);
        return;
    }

    sub PlayAutomationEvent ($event) {
        my $ptr_owned = !Affix::is_pin($event);
        my $ptr       = $ptr_owned ? Affix::malloc( Affix::sizeof( AutomationEvent() ) ) : $event;
        my $c         = Affix::cast( $ptr, AutomationEvent() );
        if ($ptr_owned) {
            $c->{frame}  = $event->{frame}  || 0;
            $c->{type}   = $event->{type}   || 0;
            $c->{params} = $event->{params} || [ 0, 0, 0, 0 ];
        }
        my $ok = eval {
            state $fn //= Affix::wrap( _raylib_lib_path(), 'PlayAutomationEvent', [ AutomationEvent() ], Affix::Void() );
            $fn->($c);
            1;
        };
        if ( !$ok ) {
            my $err;
            $ok = eval {
                state $fn_p //= Affix::wrap( _raylib_lib_path(), 'PlayAutomationEvent', [ Affix::Pointer( [ AutomationEvent() ] ) ], Affix::Void() );
                $fn_p->($ptr);
                1;
            };
            $err = $@ unless $ok;
            Affix::free($ptr) if $ptr_owned;
            die $err unless $ok;
            return;
        }
        Affix::free($ptr) if $ptr_owned;
        return;
    }
    use warnings 'redefine';

    # Manual wrappers replace raw Affix bindings for Win64 ABI stability.
    no warnings 'redefine';
    *LoadVrStereoConfig        = \&LoadVrStereoConfig;
    *BeginVrStereoMode         = \&BeginVrStereoMode;
    *UnloadVrStereoConfig      = \&UnloadVrStereoConfig;
    *LoadAutomationEventList   = \&LoadAutomationEventList;
    *UnloadAutomationEventList = \&UnloadAutomationEventList;
    *ExportAutomationEventList = \&ExportAutomationEventList;
    *SetAutomationEventList    = \&SetAutomationEventList;
    *PlayAutomationEvent       = \&PlayAutomationEvent;
    use warnings 'redefine';
    my %_manual_core = map { $_ => 1 } qw(
        LoadVrStereoConfig BeginVrStereoMode UnloadVrStereoConfig
        LoadAutomationEventList UnloadAutomationEventList ExportAutomationEventList
        SetAutomationEventList PlayAutomationEvent
    );
    @{ $EXPORT_TAGS{core} } = grep { !$_manual_core{$_} } @{ $EXPORT_TAGS{core} // [] };
    push @{ $EXPORT_TAGS{core} }, keys %_manual_core;
    use warnings 'redefine';

    # Manual wrappers replace raw Affix bindings for Win64 ABI stability.
    sub _file_path_list_to_perl ($list) {
        my $count = $list->{count} || 0;
        my @paths;
        if ( $count > 0 && $list->{paths} ) {
            my $arr = Affix::cast( $list->{paths}, Affix::Array( [ Affix::Pointer( [ Affix::Char() ] ), $count ] ) );
            for my $i ( 0 .. $count - 1 ) {
                my $p = $arr->[$i];
                if ( !defined $p ) { push @paths, ''; next; }
                if ( !ref($p) )    { push @paths, $p; next; }
                push @paths, Affix::cast( $p, Affix::String() );
            }
        }
        return { capacity => $list->{capacity} // $count, count => $count, paths => \@paths, _raw => $list };
    }
    sub LoadDirectoryFiles   ($dir)                          { _file_path_list_to_perl( _LoadDirectoryFiles($dir) ) }
    sub LoadDirectoryFilesEx ( $dir, $filter, $scanSubdirs ) { _file_path_list_to_perl( _LoadDirectoryFilesEx( $dir, $filter, $scanSubdirs ) ) }
    sub UnloadDirectoryFiles ($list) { _UnloadDirectoryFiles( ref($list) eq 'HASH' && $list->{_raw} ? $list->{_raw} : $list ) }
    sub LoadDroppedFiles ()        { _file_path_list_to_perl( _LoadDroppedFiles() ) }
    sub UnloadDroppedFiles ($list) { _UnloadDroppedFiles( ref($list) eq 'HASH' && $list->{_raw} ? $list->{_raw} : $list ) }

    sub _all() {
        state $done++ && return;
        _types();
        _colors();
        _core();
        _shapes();
        _textures();
        _text();
        _models();
        _audio();
        _math();
        _rcamera();
        _rlgl();
    }

=head1 TYPES AND CONSTANTS

=head2 C<:types>

=head3 Structs and Aliases

=over

=item C<Vector2>

Fields: x, y.

=item C<Vector3>

Fields: x, y, z.

=item C<Vector4>

Fields: x, y, z, w.

=item C<Matrix>

Fields: m12, m13, m14, m15.

=item C<Color>

Fields: r, g, b, a.

=item C<Rectangle>

Fields: x, y, width, height.

=item C<Image>

Fields: data, width, height, mipmaps, format.

=item C<Texture>

Fields: id, width, height, mipmaps, format.

=item C<RenderTexture>

Fields: id, texture, depth.

=item C<NPatchInfo>

Fields: source, left, top, right, bottom, layout.

=item C<GlyphInfo>

Fields: value, offsetX, offsetY, advanceX, image.

=item C<Font>

Fields: baseSize, glyphCount, glyphPadding, texture, recs, glyphs.

=item C<Camera3D>

Fields: position, target, up, fovy, projection.

=item C<Camera2D>

Fields: offset, target, rotation, zoom.

=item C<Mesh>

Fields: vertexCount, triangleCount, vertices, texcoords, texcoords2, normals, tangents, colors, indices, boneCount,
boneIndices, boneWeights, animVertices, animNormals, vaoId, vboId.

=item C<Shader>

Fields: id, locs.

=item C<MaterialMap>

Fields: texture, color, value.

=item C<Material>

Fields: shader, maps, params.

=item C<Transform>

Fields: translation, rotation, scale.

=item C<BoneInfo>

Fields: name, parent.

=item C<ModelSkeleton>

Fields: boneCount, bones, bindPose.

=item C<Model>

Fields: transform, meshCount, materialCount, meshes, materials, meshMaterial, skeleton, currentPose, boneMatrices.

=item C<ModelAnimation>

Fields: name, boneCount, keyframeCount, keyframePoses.

=item C<Ray>

Fields: position, direction.

=item C<RayCollision>

Fields: hit, distance, point, normal.

=item C<BoundingBox>

Fields: min, max.

=item C<Wave>

Fields: frameCount, sampleRate, sampleSize, channels, data.

=item C<AudioStream>

Fields: buffer, processor, sampleRate, sampleSize, channels.

=item C<Sound>

Fields: stream, frameCount.

=item C<Music>

Fields: stream, frameCount, looping, ctxType, ctxData.

=item C<VrDeviceInfo>

Fields: hResolution, vResolution, hScreenSize, vScreenSize, eyeToScreenDistance, lensSeparationDistance,
interpupillaryDistance, lensDistortionValues, chromaAbCorrection.

=item C<VrStereoConfig>

Fields: projection, viewOffset, leftLensCenter, rightLensCenter, leftScreenCenter, rightScreenCenter, scale, scaleIn.

=item C<FilePathList>

Fields: count.

=item C<AutomationEvent>

Fields: frame, type, params.

=item C<AutomationEventList>

Fields: capacity, count, events.

=item C<Quaternion>

Alias for C<Vector4>.

=item C<Texture2D>

Alias for C<Texture>.

=item C<TextureCubemap>

Alias for C<Texture>.

=item C<RenderTexture2D>

Alias for C<RenderTexture>.

=item C<Camera>

Alias for C<Camera3D>.

=back

=head3 Callbacks

=over

=item C<TraceLogCallback>

Logging: Redirect trace log messages

=item C<LoadFileDataCallback>

FileIO: Load binary data

=item C<SaveFileDataCallback>

FileIO: Save binary data

=item C<LoadFileTextCallback>

FileIO: Load text data

=item C<SaveFileTextCallback>

FileIO: Save text data

=item C<AudioCallback>

Audio device management functions

=back

=head3 Enums

=over

=item C<ConfigFlags>

Values: FLAG_VSYNC_HINT, FLAG_FULLSCREEN_MODE, FLAG_WINDOW_RESIZABLE, FLAG_WINDOW_UNDECORATED, FLAG_WINDOW_HIDDEN,
FLAG_WINDOW_MINIMIZED, FLAG_WINDOW_MAXIMIZED, FLAG_WINDOW_UNFOCUSED, FLAG_WINDOW_TOPMOST, FLAG_WINDOW_ALWAYS_RUN,
FLAG_WINDOW_TRANSPARENT, FLAG_WINDOW_HIGHDPI, FLAG_WINDOW_MOUSE_PASSTHROUGH, FLAG_BORDERLESS_WINDOWED_MODE,
FLAG_MSAA_4X_HINT, FLAG_INTERLACED_HINT.

=item C<TraceLogLevel>

Values: LOG_ALL, LOG_TRACE, LOG_DEBUG, LOG_INFO, LOG_WARNING, LOG_ERROR, LOG_FATAL, LOG_NONE.

=item C<KeyboardKey>

Values: KEY_NULL, KEY_APOSTROPHE, KEY_COMMA, KEY_MINUS, KEY_PERIOD, KEY_SLASH, KEY_ZERO, KEY_ONE, KEY_TWO, KEY_THREE,
KEY_FOUR, KEY_FIVE, KEY_SIX, KEY_SEVEN, KEY_EIGHT, KEY_NINE, KEY_SEMICOLON, KEY_EQUAL, KEY_A, KEY_B, KEY_C, KEY_D,
KEY_E, KEY_F, KEY_G, KEY_H, KEY_I, KEY_J, KEY_K, KEY_L, KEY_M, KEY_N, KEY_O, KEY_P, KEY_Q, KEY_R, KEY_S, KEY_T, KEY_U,
KEY_V, KEY_W, KEY_X, KEY_Y, KEY_Z, KEY_LEFT_BRACKET, KEY_BACKSLASH, KEY_RIGHT_BRACKET, KEY_GRAVE, KEY_SPACE,
KEY_ESCAPE, KEY_ENTER, KEY_TAB, KEY_BACKSPACE, KEY_INSERT, KEY_DELETE, KEY_RIGHT, KEY_LEFT, KEY_DOWN, KEY_UP,
KEY_PAGE_UP, KEY_PAGE_DOWN, KEY_HOME, KEY_END, KEY_CAPS_LOCK, KEY_SCROLL_LOCK, KEY_NUM_LOCK, KEY_PRINT_SCREEN,
KEY_PAUSE, KEY_F1, KEY_F2, KEY_F3, KEY_F4, KEY_F5, KEY_F6, KEY_F7, KEY_F8, KEY_F9, KEY_F10, KEY_F11, KEY_F12,
KEY_LEFT_SHIFT, KEY_LEFT_CONTROL, KEY_LEFT_ALT, KEY_LEFT_SUPER, KEY_RIGHT_SHIFT, KEY_RIGHT_CONTROL, KEY_RIGHT_ALT,
KEY_RIGHT_SUPER, KEY_KB_MENU, KEY_KP_0, KEY_KP_1, KEY_KP_2, KEY_KP_3, KEY_KP_4, KEY_KP_5, KEY_KP_6, KEY_KP_7, KEY_KP_8,
KEY_KP_9, KEY_KP_DECIMAL, KEY_KP_DIVIDE, KEY_KP_MULTIPLY, KEY_KP_SUBTRACT, KEY_KP_ADD, KEY_KP_ENTER, KEY_KP_EQUAL,
KEY_BACK, KEY_MENU, KEY_VOLUME_UP, KEY_VOLUME_DOWN.

=item C<MouseButton>

Values: MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE, MOUSE_BUTTON_SIDE, MOUSE_BUTTON_EXTRA,
MOUSE_BUTTON_FORWARD, MOUSE_BUTTON_BACK.

=item C<MouseCursor>

Values: MOUSE_CURSOR_DEFAULT, MOUSE_CURSOR_ARROW, MOUSE_CURSOR_IBEAM, MOUSE_CURSOR_CROSSHAIR,
MOUSE_CURSOR_POINTING_HAND, MOUSE_CURSOR_RESIZE_EW, MOUSE_CURSOR_RESIZE_NS, MOUSE_CURSOR_RESIZE_NWSE,
MOUSE_CURSOR_RESIZE_NESW, MOUSE_CURSOR_RESIZE_ALL, MOUSE_CURSOR_NOT_ALLOWED.

=item C<GamepadButton>

Values: GAMEPAD_BUTTON_UNKNOWN, GAMEPAD_BUTTON_LEFT_FACE_UP, GAMEPAD_BUTTON_LEFT_FACE_RIGHT,
GAMEPAD_BUTTON_LEFT_FACE_DOWN, GAMEPAD_BUTTON_LEFT_FACE_LEFT, GAMEPAD_BUTTON_RIGHT_FACE_UP,
GAMEPAD_BUTTON_RIGHT_FACE_RIGHT, GAMEPAD_BUTTON_RIGHT_FACE_DOWN, GAMEPAD_BUTTON_RIGHT_FACE_LEFT,
GAMEPAD_BUTTON_LEFT_TRIGGER_1, GAMEPAD_BUTTON_LEFT_TRIGGER_2, GAMEPAD_BUTTON_RIGHT_TRIGGER_1,
GAMEPAD_BUTTON_RIGHT_TRIGGER_2, GAMEPAD_BUTTON_MIDDLE_LEFT, GAMEPAD_BUTTON_MIDDLE, GAMEPAD_BUTTON_MIDDLE_RIGHT,
GAMEPAD_BUTTON_LEFT_THUMB, GAMEPAD_BUTTON_RIGHT_THUMB.

=item C<GamepadAxis>

Values: GAMEPAD_AXIS_LEFT_X, GAMEPAD_AXIS_LEFT_Y, GAMEPAD_AXIS_RIGHT_X, GAMEPAD_AXIS_RIGHT_Y,
GAMEPAD_AXIS_LEFT_TRIGGER, GAMEPAD_AXIS_RIGHT_TRIGGER.

=item C<MaterialMapIndex>

Values: MATERIAL_MAP_ALBEDO, MATERIAL_MAP_METALNESS, MATERIAL_MAP_NORMAL, MATERIAL_MAP_ROUGHNESS,
MATERIAL_MAP_OCCLUSION, MATERIAL_MAP_EMISSION, MATERIAL_MAP_HEIGHT, MATERIAL_MAP_CUBEMAP, MATERIAL_MAP_IRRADIANCE,
MATERIAL_MAP_PREFILTER, MATERIAL_MAP_BRDF.

=item C<ShaderLocationIndex>

Values: SHADER_LOC_VERTEX_POSITION, SHADER_LOC_VERTEX_TEXCOORD01, SHADER_LOC_VERTEX_TEXCOORD02,
SHADER_LOC_VERTEX_NORMAL, SHADER_LOC_VERTEX_TANGENT, SHADER_LOC_VERTEX_COLOR, SHADER_LOC_MATRIX_MVP,
SHADER_LOC_MATRIX_VIEW, SHADER_LOC_MATRIX_PROJECTION, SHADER_LOC_MATRIX_MODEL, SHADER_LOC_MATRIX_NORMAL,
SHADER_LOC_VECTOR_VIEW, SHADER_LOC_COLOR_DIFFUSE, SHADER_LOC_COLOR_SPECULAR, SHADER_LOC_COLOR_AMBIENT,
SHADER_LOC_MAP_ALBEDO, SHADER_LOC_MAP_METALNESS, SHADER_LOC_MAP_NORMAL, SHADER_LOC_MAP_ROUGHNESS,
SHADER_LOC_MAP_OCCLUSION, SHADER_LOC_MAP_EMISSION, SHADER_LOC_MAP_HEIGHT, SHADER_LOC_MAP_CUBEMAP,
SHADER_LOC_MAP_IRRADIANCE, SHADER_LOC_MAP_PREFILTER, SHADER_LOC_MAP_BRDF, SHADER_LOC_VERTEX_BONEIDS,
SHADER_LOC_VERTEX_BONEWEIGHTS, SHADER_LOC_MATRIX_BONETRANSFORMS, SHADER_LOC_VERTEX_INSTANCETRANSFORM.

=item C<ShaderUniformDataType>

Values: SHADER_UNIFORM_FLOAT, SHADER_UNIFORM_VEC2, SHADER_UNIFORM_VEC3, SHADER_UNIFORM_VEC4, SHADER_UNIFORM_INT,
SHADER_UNIFORM_IVEC2, SHADER_UNIFORM_IVEC3, SHADER_UNIFORM_IVEC4, SHADER_UNIFORM_UINT, SHADER_UNIFORM_UIVEC2,
SHADER_UNIFORM_UIVEC3, SHADER_UNIFORM_UIVEC4, SHADER_UNIFORM_SAMPLER2D.

=item C<ShaderAttributeDataType>

Values: SHADER_ATTRIB_FLOAT, SHADER_ATTRIB_VEC2, SHADER_ATTRIB_VEC3, SHADER_ATTRIB_VEC4.

=item C<PixelFormat>

Values: PIXELFORMAT_UNCOMPRESSED_GRAYSCALE, PIXELFORMAT_UNCOMPRESSED_GRAY_ALPHA, PIXELFORMAT_UNCOMPRESSED_R5G6B5,
PIXELFORMAT_UNCOMPRESSED_R8G8B8, PIXELFORMAT_UNCOMPRESSED_R5G5B5A1, PIXELFORMAT_UNCOMPRESSED_R4G4B4A4,
PIXELFORMAT_UNCOMPRESSED_R8G8B8A8, PIXELFORMAT_UNCOMPRESSED_R32, PIXELFORMAT_UNCOMPRESSED_R32G32B32,
PIXELFORMAT_UNCOMPRESSED_R32G32B32A32, PIXELFORMAT_UNCOMPRESSED_R16, PIXELFORMAT_UNCOMPRESSED_R16G16B16,
PIXELFORMAT_UNCOMPRESSED_R16G16B16A16, PIXELFORMAT_COMPRESSED_DXT1_RGB, PIXELFORMAT_COMPRESSED_DXT1_RGBA,
PIXELFORMAT_COMPRESSED_DXT3_RGBA, PIXELFORMAT_COMPRESSED_DXT5_RGBA, PIXELFORMAT_COMPRESSED_ETC1_RGB,
PIXELFORMAT_COMPRESSED_ETC2_RGB, PIXELFORMAT_COMPRESSED_ETC2_EAC_RGBA, PIXELFORMAT_COMPRESSED_PVRT_RGB,
PIXELFORMAT_COMPRESSED_PVRT_RGBA, PIXELFORMAT_COMPRESSED_ASTC_4x4_RGBA, PIXELFORMAT_COMPRESSED_ASTC_8x8_RGBA.

=item C<TextureFilter>

Values: TEXTURE_FILTER_POINT, TEXTURE_FILTER_BILINEAR, TEXTURE_FILTER_TRILINEAR, TEXTURE_FILTER_ANISOTROPIC_4X,
TEXTURE_FILTER_ANISOTROPIC_8X, TEXTURE_FILTER_ANISOTROPIC_16X.

=item C<TextureWrap>

Values: TEXTURE_WRAP_REPEAT, TEXTURE_WRAP_CLAMP, TEXTURE_WRAP_MIRROR_REPEAT, TEXTURE_WRAP_MIRROR_CLAMP.

=item C<CubemapLayout>

Values: CUBEMAP_LAYOUT_AUTO_DETECT, CUBEMAP_LAYOUT_LINE_VERTICAL, CUBEMAP_LAYOUT_LINE_HORIZONTAL,
CUBEMAP_LAYOUT_CROSS_THREE_BY_FOUR, CUBEMAP_LAYOUT_CROSS_FOUR_BY_THREE.

=item C<FontType>

Values: FONT_DEFAULT, FONT_BITMAP, FONT_SDF.

=item C<BlendMode>

Values: BLEND_ALPHA, BLEND_ADDITIVE, BLEND_MULTIPLIED, BLEND_ADD_COLORS, BLEND_SUBTRACT_COLORS,
BLEND_ALPHA_PREMULTIPLY, BLEND_CUSTOM, BLEND_CUSTOM_SEPARATE.

=item C<Gesture>

Values: GESTURE_NONE, GESTURE_TAP, GESTURE_DOUBLETAP, GESTURE_HOLD, GESTURE_DRAG, GESTURE_SWIPE_RIGHT,
GESTURE_SWIPE_LEFT, GESTURE_SWIPE_UP, GESTURE_SWIPE_DOWN, GESTURE_PINCH_IN, GESTURE_PINCH_OUT.

=item C<CameraMode>

Values: CAMERA_CUSTOM, CAMERA_FREE, CAMERA_ORBITAL, CAMERA_FIRST_PERSON, CAMERA_THIRD_PERSON.

=item C<CameraProjection>

Values: CAMERA_PERSPECTIVE, CAMERA_ORTHOGRAPHIC.

=item C<NPatchLayout>

Values: NPATCH_NINE_PATCH, NPATCH_THREE_PATCH_VERTICAL, NPATCH_THREE_PATCH_HORIZONTAL.

=back

=cut

    sub _types() {
        state $done++ && return;
        _typedef_and_export 'rAudioBuffer'    => Pointer [Void];
        _typedef_and_export 'rAudioProcessor' => Pointer [Void];
        _typedef_and_export Vector2           => Struct [ x => Float, y => Float ];
        _typedef_and_export Vector3           => Struct [ x => Float, y => Float, z => Float ];
        _typedef_and_export Vector4           => Struct [ x => Float, y => Float, z => Float, w => Float ];
        _typedef_and_export Quaternion        => Vector4();
        _typedef_and_export Matrix => Struct [
            m0  => Float,
            m4  => Float,
            m8  => Float,
            m12 => Float,
            m1  => Float,
            m5  => Float,
            m9  => Float,
            m13 => Float,
            m2  => Float,
            m6  => Float,
            m10 => Float,
            m14 => Float,
            m3  => Float,
            m7  => Float,
            m11 => Float,
            m15 => Float
        ];
        _typedef_and_export Color           => Struct [ r    => UChar, g => UChar, b     => UChar, a      => UChar ];
        _typedef_and_export Rectangle       => Struct [ x    => Float, y => Float, width => Float, height => Float ];
        _typedef_and_export Image           => Struct [ data => Pointer [Void], width => Int, height => Int, mipmaps => Int, format => Int ];
        _typedef_and_export Texture         => Struct [ id   => UInt, width => Int, height => Int, mipmaps => Int, format => Int ];
        _typedef_and_export Texture2D       => Texture();
        _typedef_and_export TextureCubemap  => Texture();
        _typedef_and_export RenderTexture   => Struct [ id => UInt, texture => Texture(), depth => Texture() ];
        _typedef_and_export RenderTexture2D => RenderTexture();
        _typedef_and_export NPatchInfo      => Struct [ source => Rectangle(), left => Int, top => Int, right => Int, bottom => Int, layout => Int ];
        _typedef_and_export GlyphInfo       => Struct [ value  => Int, offsetX => Int, offsetY => Int, advanceX => Int, image => Image() ];
        _typedef_and_export Font => Struct [
            baseSize     => Int,
            glyphCount   => Int,
            glyphPadding => Int,
            texture      => Texture2D(),
            recs         => Pointer [ Rectangle() ],
            glyphs       => Pointer [ GlyphInfo() ]
        ];
        _typedef_and_export Camera3D => Struct [ position => Vector3(), target => Vector3(), up => Vector3(), fovy => Float, projection => Int ];
        _typedef_and_export Camera   => Camera3D();
        _typedef_and_export Camera2D => Struct [ offset => Vector2(), target => Vector2(), rotation => Float, zoom => Float ];
        _typedef_and_export Mesh => Struct [
            vertexCount   => Int,
            triangleCount => Int,
            vertices      => Pointer [Float],
            texcoords     => Pointer [Float],
            texcoords2    => Pointer [Float],
            normals       => Pointer [Float],
            tangents      => Pointer [Float],
            colors        => Pointer [UChar],
            indices       => Pointer [UShort],
            boneCount     => Int,
            boneIndices   => Pointer [UChar],
            boneWeights   => Pointer [Float],
            animVertices  => Pointer [Float],
            animNormals   => Pointer [Float],
            vaoId         => UInt,
            vboId         => Pointer [UInt]
        ];
        _typedef_and_export Shader        => Struct [ id          => UInt, locs => Pointer [Int] ];
        _typedef_and_export MaterialMap   => Struct [ texture     => Texture2D(), color => Color(), value => Float ];
        _typedef_and_export Material      => Struct [ shader      => Shader(),    maps  => Pointer [ MaterialMap() ], params => Array [ Float, 4 ] ];
        _typedef_and_export Transform     => Struct [ translation => Vector3(),   rotation => Quaternion(), scale => Vector3() ];
        _typedef_and_export ModelAnimPose => Pointer [ Transform() ];
        _typedef_and_export BoneInfo      => Struct [ name => Array [ Char, 32 ], parent => Int ];
        _typedef_and_export ModelSkeleton => Struct [ boneCount => Int, bones => Pointer [ BoneInfo() ], bindPose => ModelAnimPose() ];
        _typedef_and_export Model => Struct [
            transform     => Matrix(),
            meshCount     => Int,
            materialCount => Int,
            meshes        => Pointer [ Mesh() ],
            materials     => Pointer [ Material() ],
            meshMaterial  => Pointer [Int],
            skeleton      => ModelSkeleton(),
            currentPose   => ModelAnimPose(),
            boneMatrices  => Pointer [ Matrix() ]
        ];
        _typedef_and_export ModelAnimation =>
            Struct [ name => Array [ Char, 32 ], boneCount => Int, keyframeCount => Int, keyframePoses => Pointer [ ModelAnimPose() ] ];
        _typedef_and_export Ray          => Struct [ position => Vector3(), direction => Vector3() ];
        _typedef_and_export RayCollision => Struct [ hit      => Bool, distance => Float, point => Vector3(), normal => Vector3() ];
        _typedef_and_export BoundingBox  => Struct [ min      => Vector3(), max => Vector3() ];
        _typedef_and_export Wave => Struct [ frameCount => UInt, sampleRate => UInt, sampleSize => UInt, channels => UInt, data => Pointer [Void] ];
        _typedef_and_export AudioStream => Struct [
            buffer     => Pointer [ rAudioBuffer() ],
            processor  => Pointer [ rAudioProcessor() ],
            sampleRate => UInt,
            sampleSize => UInt,
            channels   => UInt
        ];
        _typedef_and_export Sound => Struct [ stream => AudioStream(), frameCount => UInt ];
        _typedef_and_export Music =>
            Struct [ stream => AudioStream(), frameCount => UInt, looping => Bool, ctxType => Int, ctxData => Pointer [Void] ];
        _typedef_and_export VrDeviceInfo => Struct [
            hResolution            => Int,
            vResolution            => Int,
            hScreenSize            => Float,
            vScreenSize            => Float,
            eyeToScreenDistance    => Float,
            lensSeparationDistance => Float,
            interpupillaryDistance => Float,
            lensDistortionValues   => Array [ Float, 4 ],
            chromaAbCorrection     => Array [ Float, 4 ]
        ];
        _typedef_and_export VrStereoConfig => Struct [
            projection        => Array [ Matrix(), 2 ],
            viewOffset        => Array [ Matrix(), 2 ],
            leftLensCenter    => Array [ Float,    2 ],
            rightLensCenter   => Array [ Float,    2 ],
            leftScreenCenter  => Array [ Float,    2 ],
            rightScreenCenter => Array [ Float,    2 ],
            scale             => Array [ Float,    2 ],
            scaleIn           => Array [ Float,    2 ]
        ];
        _typedef_and_export FilePathList         => Struct [ capacity => UInt, count => UInt, paths  => Pointer [Void] ];
        _typedef_and_export AutomationEvent      => Struct [ frame    => UInt, type  => UInt, params => Array [ Int, 4 ] ];
        _typedef_and_export AutomationEventList  => Struct [ capacity => UInt, count => UInt, events => Pointer [ AutomationEvent() ] ];
        _typedef_and_export TraceLogCallback     => Pointer [Void];
        _typedef_and_export LoadFileDataCallback => Callback [ [ String, Pointer [Int] ] => Pointer [UChar] ];
        _typedef_and_export SaveFileDataCallback => Callback [ [ String, Pointer [Void], Int ] => Bool ];
        _typedef_and_export LoadFileTextCallback => Callback [ [String] => Pointer [Char] ];
        _typedef_and_export SaveFileTextCallback => Callback [ [ String, String ] => Bool ];
        _typedef_and_export AudioCallback        => Callback [ [ Pointer [Void], UInt ] => Void ];
        _enum_and_export ConfigFlags => [
            [ FLAG_VSYNC_HINT               => 0x00000040 ],
            [ FLAG_FULLSCREEN_MODE          => 0x00000002 ],
            [ FLAG_WINDOW_RESIZABLE         => 0x00000004 ],
            [ FLAG_WINDOW_UNDECORATED       => 0x00000008 ],
            [ FLAG_WINDOW_HIDDEN            => 0x00000080 ],
            [ FLAG_WINDOW_MINIMIZED         => 0x00000200 ],
            [ FLAG_WINDOW_MAXIMIZED         => 0x00000400 ],
            [ FLAG_WINDOW_UNFOCUSED         => 0x00000800 ],
            [ FLAG_WINDOW_TOPMOST           => 0x00001000 ],
            [ FLAG_WINDOW_ALWAYS_RUN        => 0x00000100 ],
            [ FLAG_WINDOW_TRANSPARENT       => 0x00000010 ],
            [ FLAG_WINDOW_HIGHDPI           => 0x00002000 ],
            [ FLAG_WINDOW_MOUSE_PASSTHROUGH => 0x00004000 ],
            [ FLAG_BORDERLESS_WINDOWED_MODE => 0x00008000 ],
            [ FLAG_MSAA_4X_HINT             => 0x00000020 ],
            [ FLAG_INTERLACED_HINT          => 0x00010000 ]
        ];
        _enum_and_export TraceLogLevel =>
            [ [ LOG_ALL => 0 ], 'LOG_TRACE', 'LOG_DEBUG', 'LOG_INFO', 'LOG_WARNING', 'LOG_ERROR', 'LOG_FATAL', 'LOG_NONE' ];
        _enum_and_export KeyboardKey => [
            [ KEY_NULL          => 0 ],
            [ KEY_APOSTROPHE    => 39 ],
            [ KEY_COMMA         => 44 ],
            [ KEY_MINUS         => 45 ],
            [ KEY_PERIOD        => 46 ],
            [ KEY_SLASH         => 47 ],
            [ KEY_ZERO          => 48 ],
            [ KEY_ONE           => 49 ],
            [ KEY_TWO           => 50 ],
            [ KEY_THREE         => 51 ],
            [ KEY_FOUR          => 52 ],
            [ KEY_FIVE          => 53 ],
            [ KEY_SIX           => 54 ],
            [ KEY_SEVEN         => 55 ],
            [ KEY_EIGHT         => 56 ],
            [ KEY_NINE          => 57 ],
            [ KEY_SEMICOLON     => 59 ],
            [ KEY_EQUAL         => 61 ],
            [ KEY_A             => 65 ],
            [ KEY_B             => 66 ],
            [ KEY_C             => 67 ],
            [ KEY_D             => 68 ],
            [ KEY_E             => 69 ],
            [ KEY_F             => 70 ],
            [ KEY_G             => 71 ],
            [ KEY_H             => 72 ],
            [ KEY_I             => 73 ],
            [ KEY_J             => 74 ],
            [ KEY_K             => 75 ],
            [ KEY_L             => 76 ],
            [ KEY_M             => 77 ],
            [ KEY_N             => 78 ],
            [ KEY_O             => 79 ],
            [ KEY_P             => 80 ],
            [ KEY_Q             => 81 ],
            [ KEY_R             => 82 ],
            [ KEY_S             => 83 ],
            [ KEY_T             => 84 ],
            [ KEY_U             => 85 ],
            [ KEY_V             => 86 ],
            [ KEY_W             => 87 ],
            [ KEY_X             => 88 ],
            [ KEY_Y             => 89 ],
            [ KEY_Z             => 90 ],
            [ KEY_LEFT_BRACKET  => 91 ],
            [ KEY_BACKSLASH     => 92 ],
            [ KEY_RIGHT_BRACKET => 93 ],
            [ KEY_GRAVE         => 96 ],
            [ KEY_SPACE         => 32 ],
            [ KEY_ESCAPE        => 256 ],
            [ KEY_ENTER         => 257 ],
            [ KEY_TAB           => 258 ],
            [ KEY_BACKSPACE     => 259 ],
            [ KEY_INSERT        => 260 ],
            [ KEY_DELETE        => 261 ],
            [ KEY_RIGHT         => 262 ],
            [ KEY_LEFT          => 263 ],
            [ KEY_DOWN          => 264 ],
            [ KEY_UP            => 265 ],
            [ KEY_PAGE_UP       => 266 ],
            [ KEY_PAGE_DOWN     => 267 ],
            [ KEY_HOME          => 268 ],
            [ KEY_END           => 269 ],
            [ KEY_CAPS_LOCK     => 280 ],
            [ KEY_SCROLL_LOCK   => 281 ],
            [ KEY_NUM_LOCK      => 282 ],
            [ KEY_PRINT_SCREEN  => 283 ],
            [ KEY_PAUSE         => 284 ],
            [ KEY_F1            => 290 ],
            [ KEY_F2            => 291 ],
            [ KEY_F3            => 292 ],
            [ KEY_F4            => 293 ],
            [ KEY_F5            => 294 ],
            [ KEY_F6            => 295 ],
            [ KEY_F7            => 296 ],
            [ KEY_F8            => 297 ],
            [ KEY_F9            => 298 ],
            [ KEY_F10           => 299 ],
            [ KEY_F11           => 300 ],
            [ KEY_F12           => 301 ],
            [ KEY_LEFT_SHIFT    => 340 ],
            [ KEY_LEFT_CONTROL  => 341 ],
            [ KEY_LEFT_ALT      => 342 ],
            [ KEY_LEFT_SUPER    => 343 ],
            [ KEY_RIGHT_SHIFT   => 344 ],
            [ KEY_RIGHT_CONTROL => 345 ],
            [ KEY_RIGHT_ALT     => 346 ],
            [ KEY_RIGHT_SUPER   => 347 ],
            [ KEY_KB_MENU       => 348 ],
            [ KEY_KP_0          => 320 ],
            [ KEY_KP_1          => 321 ],
            [ KEY_KP_2          => 322 ],
            [ KEY_KP_3          => 323 ],
            [ KEY_KP_4          => 324 ],
            [ KEY_KP_5          => 325 ],
            [ KEY_KP_6          => 326 ],
            [ KEY_KP_7          => 327 ],
            [ KEY_KP_8          => 328 ],
            [ KEY_KP_9          => 329 ],
            [ KEY_KP_DECIMAL    => 330 ],
            [ KEY_KP_DIVIDE     => 331 ],
            [ KEY_KP_MULTIPLY   => 332 ],
            [ KEY_KP_SUBTRACT   => 333 ],
            [ KEY_KP_ADD        => 334 ],
            [ KEY_KP_ENTER      => 335 ],
            [ KEY_KP_EQUAL      => 336 ],
            [ KEY_BACK          => 4 ],
            [ KEY_MENU          => 5 ],
            [ KEY_VOLUME_UP     => 24 ],
            [ KEY_VOLUME_DOWN   => 25 ]
        ];
        _enum_and_export MouseButton => [
            [ MOUSE_BUTTON_LEFT    => 0 ],
            [ MOUSE_BUTTON_RIGHT   => 1 ],
            [ MOUSE_BUTTON_MIDDLE  => 2 ],
            [ MOUSE_BUTTON_SIDE    => 3 ],
            [ MOUSE_BUTTON_EXTRA   => 4 ],
            [ MOUSE_BUTTON_FORWARD => 5 ],
            [ MOUSE_BUTTON_BACK    => 6 ]
        ];
        _enum_and_export MouseCursor => [
            [ MOUSE_CURSOR_DEFAULT       => 0 ],
            [ MOUSE_CURSOR_ARROW         => 1 ],
            [ MOUSE_CURSOR_IBEAM         => 2 ],
            [ MOUSE_CURSOR_CROSSHAIR     => 3 ],
            [ MOUSE_CURSOR_POINTING_HAND => 4 ],
            [ MOUSE_CURSOR_RESIZE_EW     => 5 ],
            [ MOUSE_CURSOR_RESIZE_NS     => 6 ],
            [ MOUSE_CURSOR_RESIZE_NWSE   => 7 ],
            [ MOUSE_CURSOR_RESIZE_NESW   => 8 ],
            [ MOUSE_CURSOR_RESIZE_ALL    => 9 ],
            [ MOUSE_CURSOR_NOT_ALLOWED   => 10 ]
        ];
        _enum_and_export GamepadButton => [
            [ GAMEPAD_BUTTON_UNKNOWN => 0 ],   'GAMEPAD_BUTTON_LEFT_FACE_UP',
            'GAMEPAD_BUTTON_LEFT_FACE_RIGHT',  'GAMEPAD_BUTTON_LEFT_FACE_DOWN',
            'GAMEPAD_BUTTON_LEFT_FACE_LEFT',   'GAMEPAD_BUTTON_RIGHT_FACE_UP',
            'GAMEPAD_BUTTON_RIGHT_FACE_RIGHT', 'GAMEPAD_BUTTON_RIGHT_FACE_DOWN',
            'GAMEPAD_BUTTON_RIGHT_FACE_LEFT',  'GAMEPAD_BUTTON_LEFT_TRIGGER_1',
            'GAMEPAD_BUTTON_LEFT_TRIGGER_2',   'GAMEPAD_BUTTON_RIGHT_TRIGGER_1',
            'GAMEPAD_BUTTON_RIGHT_TRIGGER_2',  'GAMEPAD_BUTTON_MIDDLE_LEFT',
            'GAMEPAD_BUTTON_MIDDLE',           'GAMEPAD_BUTTON_MIDDLE_RIGHT',
            'GAMEPAD_BUTTON_LEFT_THUMB',       'GAMEPAD_BUTTON_RIGHT_THUMB'
        ];
        _enum_and_export GamepadAxis => [
            [ GAMEPAD_AXIS_LEFT_X        => 0 ],
            [ GAMEPAD_AXIS_LEFT_Y        => 1 ],
            [ GAMEPAD_AXIS_RIGHT_X       => 2 ],
            [ GAMEPAD_AXIS_RIGHT_Y       => 3 ],
            [ GAMEPAD_AXIS_LEFT_TRIGGER  => 4 ],
            [ GAMEPAD_AXIS_RIGHT_TRIGGER => 5 ]
        ];
        _enum_and_export MaterialMapIndex => [
            [ MATERIAL_MAP_ALBEDO => 0 ], 'MATERIAL_MAP_METALNESS', 'MATERIAL_MAP_NORMAL', 'MATERIAL_MAP_ROUGHNESS',
            'MATERIAL_MAP_OCCLUSION',     'MATERIAL_MAP_EMISSION',  'MATERIAL_MAP_HEIGHT', 'MATERIAL_MAP_CUBEMAP',
            'MATERIAL_MAP_IRRADIANCE',    'MATERIAL_MAP_PREFILTER', 'MATERIAL_MAP_BRDF'
        ];
        _enum_and_export ShaderLocationIndex => [
            [ SHADER_LOC_VERTEX_POSITION => 0 ], 'SHADER_LOC_VERTEX_TEXCOORD01',
            'SHADER_LOC_VERTEX_TEXCOORD02',      'SHADER_LOC_VERTEX_NORMAL',
            'SHADER_LOC_VERTEX_TANGENT',         'SHADER_LOC_VERTEX_COLOR',
            'SHADER_LOC_MATRIX_MVP',             'SHADER_LOC_MATRIX_VIEW',
            'SHADER_LOC_MATRIX_PROJECTION',      'SHADER_LOC_MATRIX_MODEL',
            'SHADER_LOC_MATRIX_NORMAL',          'SHADER_LOC_VECTOR_VIEW',
            'SHADER_LOC_COLOR_DIFFUSE',          'SHADER_LOC_COLOR_SPECULAR',
            'SHADER_LOC_COLOR_AMBIENT',          'SHADER_LOC_MAP_ALBEDO',
            'SHADER_LOC_MAP_METALNESS',          'SHADER_LOC_MAP_NORMAL',
            'SHADER_LOC_MAP_ROUGHNESS',          'SHADER_LOC_MAP_OCCLUSION',
            'SHADER_LOC_MAP_EMISSION',           'SHADER_LOC_MAP_HEIGHT',
            'SHADER_LOC_MAP_CUBEMAP',            'SHADER_LOC_MAP_IRRADIANCE',
            'SHADER_LOC_MAP_PREFILTER',          'SHADER_LOC_MAP_BRDF',
            'SHADER_LOC_VERTEX_BONEIDS',         'SHADER_LOC_VERTEX_BONEWEIGHTS',
            'SHADER_LOC_MATRIX_BONETRANSFORMS',  'SHADER_LOC_VERTEX_INSTANCETRANSFORM'
        ];
        _enum_and_export ShaderUniformDataType => [
            [ SHADER_UNIFORM_FLOAT => 0 ], 'SHADER_UNIFORM_VEC2',   'SHADER_UNIFORM_VEC3',   'SHADER_UNIFORM_VEC4',
            'SHADER_UNIFORM_INT',          'SHADER_UNIFORM_IVEC2',  'SHADER_UNIFORM_IVEC3',  'SHADER_UNIFORM_IVEC4',
            'SHADER_UNIFORM_UINT',         'SHADER_UNIFORM_UIVEC2', 'SHADER_UNIFORM_UIVEC3', 'SHADER_UNIFORM_UIVEC4',
            'SHADER_UNIFORM_SAMPLER2D'
        ];
        _enum_and_export ShaderAttributeDataType =>
            [ [ SHADER_ATTRIB_FLOAT => 0 ], 'SHADER_ATTRIB_VEC2', 'SHADER_ATTRIB_VEC3', 'SHADER_ATTRIB_VEC4' ];
        _enum_and_export PixelFormat => [
            [ PIXELFORMAT_UNCOMPRESSED_GRAYSCALE => 1 ], 'PIXELFORMAT_UNCOMPRESSED_GRAY_ALPHA',
            'PIXELFORMAT_UNCOMPRESSED_R5G6B5',           'PIXELFORMAT_UNCOMPRESSED_R8G8B8',
            'PIXELFORMAT_UNCOMPRESSED_R5G5B5A1',         'PIXELFORMAT_UNCOMPRESSED_R4G4B4A4',
            'PIXELFORMAT_UNCOMPRESSED_R8G8B8A8',         'PIXELFORMAT_UNCOMPRESSED_R32',
            'PIXELFORMAT_UNCOMPRESSED_R32G32B32',        'PIXELFORMAT_UNCOMPRESSED_R32G32B32A32',
            'PIXELFORMAT_UNCOMPRESSED_R16',              'PIXELFORMAT_UNCOMPRESSED_R16G16B16',
            'PIXELFORMAT_UNCOMPRESSED_R16G16B16A16',     'PIXELFORMAT_COMPRESSED_DXT1_RGB',
            'PIXELFORMAT_COMPRESSED_DXT1_RGBA',          'PIXELFORMAT_COMPRESSED_DXT3_RGBA',
            'PIXELFORMAT_COMPRESSED_DXT5_RGBA',          'PIXELFORMAT_COMPRESSED_ETC1_RGB',
            'PIXELFORMAT_COMPRESSED_ETC2_RGB',           'PIXELFORMAT_COMPRESSED_ETC2_EAC_RGBA',
            'PIXELFORMAT_COMPRESSED_PVRT_RGB',           'PIXELFORMAT_COMPRESSED_PVRT_RGBA',
            'PIXELFORMAT_COMPRESSED_ASTC_4x4_RGBA',      'PIXELFORMAT_COMPRESSED_ASTC_8x8_RGBA'
        ];
        _enum_and_export TextureFilter => [
            [ TEXTURE_FILTER_POINT => 0 ],   'TEXTURE_FILTER_BILINEAR', 'TEXTURE_FILTER_TRILINEAR', 'TEXTURE_FILTER_ANISOTROPIC_4X',
            'TEXTURE_FILTER_ANISOTROPIC_8X', 'TEXTURE_FILTER_ANISOTROPIC_16X'
        ];
        _enum_and_export TextureWrap =>
            [ [ TEXTURE_WRAP_REPEAT => 0 ], 'TEXTURE_WRAP_CLAMP', 'TEXTURE_WRAP_MIRROR_REPEAT', 'TEXTURE_WRAP_MIRROR_CLAMP' ];
        _enum_and_export CubemapLayout => [
            [ CUBEMAP_LAYOUT_AUTO_DETECT => 0 ], 'CUBEMAP_LAYOUT_LINE_VERTICAL',
            'CUBEMAP_LAYOUT_LINE_HORIZONTAL',    'CUBEMAP_LAYOUT_CROSS_THREE_BY_FOUR',
            'CUBEMAP_LAYOUT_CROSS_FOUR_BY_THREE'
        ];
        _enum_and_export FontType => [ [ FONT_DEFAULT => 0 ], 'FONT_BITMAP', 'FONT_SDF' ];
        _enum_and_export BlendMode => [
            [ BLEND_ALPHA => 0 ],    'BLEND_ADDITIVE',          'BLEND_MULTIPLIED', 'BLEND_ADD_COLORS',
            'BLEND_SUBTRACT_COLORS', 'BLEND_ALPHA_PREMULTIPLY', 'BLEND_CUSTOM',     'BLEND_CUSTOM_SEPARATE'
        ];
        _enum_and_export Gesture => [
            [ GESTURE_NONE        => 0 ],
            [ GESTURE_TAP         => 1 ],
            [ GESTURE_DOUBLETAP   => 2 ],
            [ GESTURE_HOLD        => 4 ],
            [ GESTURE_DRAG        => 8 ],
            [ GESTURE_SWIPE_RIGHT => 16 ],
            [ GESTURE_SWIPE_LEFT  => 32 ],
            [ GESTURE_SWIPE_UP    => 64 ],
            [ GESTURE_SWIPE_DOWN  => 128 ],
            [ GESTURE_PINCH_IN    => 256 ],
            [ GESTURE_PINCH_OUT   => 512 ]
        ];
        _enum_and_export CameraMode => [ [ CAMERA_CUSTOM => 0 ], 'CAMERA_FREE', 'CAMERA_ORBITAL', 'CAMERA_FIRST_PERSON', 'CAMERA_THIRD_PERSON' ];
        _enum_and_export CameraProjection => [ [ CAMERA_PERSPECTIVE => 0 ], 'CAMERA_ORTHOGRAPHIC' ];
        _enum_and_export NPatchLayout     => [ [ NPATCH_NINE_PATCH => 0 ], 'NPATCH_THREE_PATCH_VERTICAL', 'NPATCH_THREE_PATCH_HORIZONTAL' ];
    }

=head2 C<:colors>

Named raylib colors as C<Color> hash references.

=over

=item C<LIGHTGRAY>, C<GRAY>, C<DARKGRAY>, C<YELLOW>, C<GOLD>, C<ORANGE>, C<PINK>, C<RED>, C<MAROON>, C<GREEN>, C<LIME>, C<DARKGREEN>, C<SKYBLUE>, C<BLUE>, C<DARKBLUE>, C<PURPLE>, C<VIOLET>, C<DARKPURPLE>, C<BEIGE>, C<BROWN>, C<DARKBROWN>, C<WHITE>, C<BLACK>, C<BLANK>, C<MAGENTA>, C<RAYWHITE>

Each returns a fresh C<< { r, g, b, a } >> hash reference.

=back

=cut

    my %COLORS = (
        LIGHTGRAY  => [ 200, 200, 200, 255 ],
        GRAY       => [ 130, 130, 130, 255 ],
        DARKGRAY   => [ 80,  80,  80,  255 ],
        YELLOW     => [ 253, 249, 0,   255 ],
        GOLD       => [ 255, 203, 0,   255 ],
        ORANGE     => [ 255, 161, 0,   255 ],
        PINK       => [ 255, 109, 194, 255 ],
        RED        => [ 230, 41,  55,  255 ],
        MAROON     => [ 190, 33,  55,  255 ],
        GREEN      => [ 0,   228, 48,  255 ],
        LIME       => [ 0,   158, 47,  255 ],
        DARKGREEN  => [ 0,   117, 44,  255 ],
        SKYBLUE    => [ 102, 191, 255, 255 ],
        BLUE       => [ 0,   121, 241, 255 ],
        DARKBLUE   => [ 0,   82,  172, 255 ],
        PURPLE     => [ 200, 122, 255, 255 ],
        VIOLET     => [ 135, 60,  190, 255 ],
        DARKPURPLE => [ 112, 31,  126, 255 ],
        BEIGE      => [ 211, 176, 131, 255 ],
        BROWN      => [ 127, 106, 79,  255 ],
        DARKBROWN  => [ 76,  63,  47,  255 ],
        WHITE      => [ 255, 255, 255, 255 ],
        BLACK      => [ 0,   0,   0,   255 ],
        BLANK      => [ 0,   0,   0,   0 ],
        MAGENTA    => [ 255, 0,   255, 255 ],
        RAYWHITE   => [ 245, 245, 245, 255 ]
    );

    sub _colors() {
        state $done++ && return;
        for my $name ( sort keys %COLORS ) {
            my @rgba = @{ $COLORS{$name} };
            _func_and_export $name, sub { { r => $rgba[0], g => $rgba[1], b => $rgba[2], a => $rgba[3] } };
        }
    }

=head2 C<:core>

Module: rcore - Window/graphics device, input handling, gestures, and camera system functions.

=over

=item C<InitWindow($width, $height, $title)>

Initialize window and OpenGL context

=item C<CloseWindow()>

Close window and unload OpenGL context

=item C<WindowShouldClose()>

Check if application should close (KEY_ESCAPE pressed or windows close icon clicked)

=item C<IsWindowReady()>

Check if window has been initialized successfully

=item C<IsWindowFullscreen()>

Check if window is currently fullscreen

=item C<IsWindowHidden()>

Check if window is currently hidden

=item C<IsWindowMinimized()>

Check if window is currently minimized

=item C<IsWindowMaximized()>

Check if window is currently maximized

=item C<IsWindowFocused()>

Check if window is currently focused

=item C<IsWindowResized()>

Check if window has been resized last frame

=item C<IsWindowState($flag)>

Check if one specific window flag is enabled

=item C<SetWindowState($flags)>

Set window configuration state using flags

=item C<ClearWindowState($flags)>

Clear window configuration state flags

=item C<ToggleFullscreen()>

Toggle window state: fullscreen/windowed, resizes monitor to match window resolution

=item C<ToggleBorderlessWindowed()>

Toggle window state: borderless windowed, resizes window to match monitor resolution

=item C<MaximizeWindow()>

Set window state: maximized, if resizable

=item C<MinimizeWindow()>

Set window state: minimized, if resizable

=item C<RestoreWindow()>

Restore window from being minimized/maximized

=item C<SetWindowIcon($image)>

Set icon for window (single image, RGBA 32bit)

=item C<SetWindowIcons($images, $count)>

Set icon for window (multiple images, RGBA 32bit)

=item C<SetWindowTitle($title)>

Set title for window

=item C<SetWindowPosition($x, $y)>

Set window position on screen

=item C<SetWindowMonitor($monitor)>

Set monitor for the current window

=item C<SetWindowMinSize($width, $height)>

Set window minimum dimensions (for FLAG_WINDOW_RESIZABLE)

=item C<SetWindowMaxSize($width, $height)>

Set window maximum dimensions (for FLAG_WINDOW_RESIZABLE)

=item C<SetWindowSize($width, $height)>

Set window dimensions

=item C<SetWindowOpacity($opacity)>

Set window opacity [0.0f..1.0f]

=item C<SetWindowFocused()>

Set window focused

=item C<GetWindowHandle()>

Get native window handle

=item C<GetScreenWidth()>

Get current screen width

=item C<GetScreenHeight()>

Get current screen height

=item C<GetRenderWidth()>

Get current render width (it considers HiDPI)

=item C<GetRenderHeight()>

Get current render height (it considers HiDPI)

=item C<GetMonitorCount()>

Get number of connected monitors

=item C<GetCurrentMonitor()>

Get current monitor where window is placed

=item C<GetMonitorPosition($monitor)>

Get specified monitor position

=item C<GetMonitorWidth($monitor)>

Get specified monitor width (current video mode used by monitor)

=item C<GetMonitorHeight($monitor)>

Get specified monitor height (current video mode used by monitor)

=item C<GetMonitorPhysicalWidth($monitor)>

Get specified monitor physical width in millimetres

=item C<GetMonitorPhysicalHeight($monitor)>

Get specified monitor physical height in millimetres

=item C<GetMonitorRefreshRate($monitor)>

Get specified monitor refresh rate

=item C<GetWindowPosition()>

Get window position XY on monitor

=item C<GetWindowScaleDPI()>

Get window scale DPI factor

=item C<GetMonitorName($monitor)>

Get the human-readable, UTF-8 encoded name of the specified monitor

=item C<SetClipboardText($text)>

Set clipboard text content

=item C<GetClipboardText()>

Get clipboard text content

=item C<GetClipboardImage()>

Get clipboard image content

=item C<EnableEventWaiting()>

Enable waiting for events on EndDrawing(), no automatic event polling

=item C<DisableEventWaiting()>

Disable waiting for events on EndDrawing(), automatic events polling

=item C<ShowCursor()>

Shows cursor

=item C<HideCursor()>

Hides cursor

=item C<IsCursorHidden()>

Check if cursor is not visible

=item C<EnableCursor()>

Enables cursor (unlock cursor)

=item C<DisableCursor()>

Disables cursor (lock cursor)

=item C<IsCursorOnScreen()>

Check if cursor is on the screen

=item C<ClearBackground($color)>

Set background color (framebuffer clear color)

=item C<BeginDrawing()>

Setup canvas (framebuffer) to start drawing

=item C<EndDrawing()>

End canvas drawing and swap buffers (double buffering)

=item C<BeginMode2D($camera)>

Begin 2D mode with custom camera (2D)

=item C<EndMode2D()>

Ends 2D mode with custom camera

=item C<BeginMode3D($camera)>

Begin 3D mode with custom camera (3D)

=item C<EndMode3D()>

Ends 3D mode and returns to default 2D orthographic mode

=item C<BeginTextureMode($target)>

Begin drawing to render texture

=item C<EndTextureMode()>

Ends drawing to render texture

=item C<BeginShaderMode($shader)>

Begin custom shader drawing

=item C<EndShaderMode()>

End custom shader drawing (use default shader)

=item C<BeginBlendMode($mode)>

Begin blending mode (alpha, additive, multiplied, subtract, custom)

=item C<EndBlendMode()>

End blending mode (reset to default: alpha blending)

=item C<BeginScissorMode($x, $y, $width, $height)>

Begin scissor mode (define screen area for following drawing)

=item C<EndScissorMode()>

End scissor mode

=item C<BeginVrStereoMode($config)>

Begin stereo rendering (requires VR simulator)

=item C<EndVrStereoMode()>

End stereo rendering (requires VR simulator)

=item C<LoadVrStereoConfig($device)>

Load VR stereo config for VR simulator device parameters

=item C<UnloadVrStereoConfig($config)>

Unload VR stereo config

=item C<LoadShader($vsFileName, $fsFileName)>

Load shader from files and bind default locations

=item C<LoadShaderFromMemory($vsCode, $fsCode)>

Load shader from code strings and bind default locations

=item C<IsShaderValid($shader)>

Check if a shader is valid (loaded on GPU)

=item C<GetShaderLocation($shader, $uniformName)>

Get shader uniform location

=item C<GetShaderLocationAttrib($shader, $attribName)>

Get shader attribute location

=item C<SetShaderValue($shader, $locIndex, $value, $uniformType)>

Set shader uniform value

=item C<SetShaderValueV($shader, $locIndex, $value, $uniformType, $count)>

Set shader uniform value vector

=item C<SetShaderValueMatrix($shader, $locIndex, $mat)>

Set shader uniform value (matrix 4x4)

=item C<SetShaderValueTexture($shader, $locIndex, $texture)>

Set shader uniform value and bind the texture (sampler2d)

=item C<UnloadShader($shader)>

Unload shader from GPU memory (VRAM)

=item C<GetScreenToWorldRay($position, $camera)>

Get a ray trace from screen position (i.e mouse)

=item C<GetScreenToWorldRayEx($position, $camera, $width, $height)>

Get a ray trace from screen position (i.e mouse) in a viewport

=item C<GetWorldToScreen($position, $camera)>

Get the screen space position for a 3d world space position

=item C<GetWorldToScreenEx($position, $camera, $width, $height)>

Get size position for a 3d world space position

=item C<GetWorldToScreen2D($position, $camera)>

Get the screen space position for a 2d camera world space position

=item C<GetScreenToWorld2D($position, $camera)>

Get the world space position for a 2d camera screen space position

=item C<GetCameraMatrix($camera)>

Get camera transform matrix (view matrix)

=item C<GetCameraMatrix2D($camera)>

Get camera 2d transform matrix

=item C<SetTargetFPS($fps)>

Set target FPS (maximum)

=item C<GetFrameTime()>

Get time in seconds for last frame drawn (delta time)

=item C<GetTime()>

Get elapsed time in seconds since InitWindow()

=item C<GetFPS()>

Get current FPS

=item C<SwapScreenBuffer()>

Swap back buffer with front buffer (screen drawing)

=item C<PollInputEvents()>

Register all input events

=item C<WaitTime($seconds)>

Wait for some time (halt program execution)

=item C<SetRandomSeed($seed)>

Set the seed for the random number generator

=item C<GetRandomValue($min, $max)>

Get a random value between min and max (both included)

=item C<LoadRandomSequence($count, $min, $max)>

Load random values sequence, no values repeated

=item C<UnloadRandomSequence($sequence)>

Unload random values sequence

=item C<TakeScreenshot($fileName)>

Takes a screenshot of current screen (filename extension defines format)

=item C<SetConfigFlags($flags)>

Setup init configuration flags (view FLAGS)

=item C<OpenURL($url)>

Open URL with default system browser (if available)

=item C<SetTraceLogLevel($logLevel)>

Set the current threshold (minimum) log level

=item C<TraceLog($logLevel, $text, $arg2)>

Show trace log messages (LOG_DEBUG, LOG_INFO, LOG_WARNING, LOG_ERROR...)

=item C<SetTraceLogCallback($callback)>

Set custom trace log

=item C<MemAlloc($size)>

Internal memory allocator

=item C<MemRealloc($ptr, $size)>

Internal memory reallocator

=item C<MemFree($ptr)>

Internal memory free

=item C<LoadFileData($fileName, $dataSize)>

Load file data as byte array (read)

=item C<UnloadFileData($data)>

Unload file data allocated by LoadFileData()

=item C<SaveFileData($fileName, $data, $dataSize)>

Save data to file from byte array (write), returns true on success

=item C<ExportDataAsCode($data, $dataSize, $fileName)>

Export data to code (.h), returns true on success

=item C<LoadFileText($fileName)>

Load text data from file (read), returns a '\0' terminated string

=item C<UnloadFileText($text)>

Unload file text data allocated by LoadFileText()

=item C<SaveFileText($fileName, $text)>

Save text data to file (write), string must be '\0' terminated, returns true on success

=item C<SetLoadFileDataCallback($callback)>

Set custom file binary data loader

=item C<SetSaveFileDataCallback($callback)>

Set custom file binary data saver

=item C<SetLoadFileTextCallback($callback)>

Set custom file text data loader

=item C<SetSaveFileTextCallback($callback)>

Set custom file text data saver

=item C<FileRename($fileName, $fileRename)>

Rename file (if exists)

=item C<FileRemove($fileName)>

Remove file (if exists)

=item C<FileCopy($srcPath, $dstPath)>

Copy file from one path to another, dstPath created if it doesn't exist

=item C<FileMove($srcPath, $dstPath)>

Move file from one directory to another, dstPath created if it doesn't exist

=item C<FileTextReplace($fileName, $search, $replacement)>

Replace text in an existing file

=item C<FileTextFindIndex($fileName, $search)>

Find text in existing file

=item C<FileExists($fileName)>

Check if file exists

=item C<DirectoryExists($dirPath)>

Check if a directory path exists

=item C<IsFileExtension($fileName, $ext)>

Check file extension (recommended include point: .png, .wav)

=item C<GetFileLength($fileName)>

Get file length in bytes (NOTE: GetFileSize() conflicts with windows.h)

=item C<GetFileModTime($fileName)>

Get file modification time (last write time)

=item C<GetFileExtension($fileName)>

Get pointer to extension for a filename string (includes dot: '.png')

=item C<GetFileName($filePath)>

Get pointer to filename for a path string

=item C<GetFileNameWithoutExt($filePath)>

Get filename string without extension (uses static string)

=item C<GetDirectoryPath($filePath)>

Get full path for a given fileName with path (uses static string)

=item C<GetPrevDirectoryPath($dirPath)>

Get previous directory path for a given path (uses static string)

=item C<GetWorkingDirectory()>

Get current working directory (uses static string)

=item C<GetApplicationDirectory()>

Get the directory of the running application (uses static string)

=item C<MakeDirectory($dirPath)>

Create directories (including full path requested), returns 0 on success

=item C<ChangeDirectory($dirPath)>

Change working directory, return true on success

=item C<IsPathFile($path)>

Check if a given path is a file or a directory

=item C<IsFileNameValid($fileName)>

Check if fileName is valid for the platform/OS

=item C<LoadDirectoryFiles($dirPath)>

Load directory filepaths, files and directories, no subdirs scan

=item C<LoadDirectoryFilesEx($basePath, $filter, $scanSubdirs)>

Load directory filepaths with extension filtering and subdir scan; some filters available: "*.*", "FILES*", "DIRS*"

=item C<UnloadDirectoryFiles($files)>

Unload filepaths

=item C<IsFileDropped()>

Check if a file has been dropped into window

=item C<LoadDroppedFiles()>

Load dropped filepaths

=item C<UnloadDroppedFiles($files)>

Unload dropped filepaths

=item C<GetDirectoryFileCount($dirPath)>

Get the file count in a directory

=item C<GetDirectoryFileCountEx($basePath, $filter, $scanSubdirs)>

Get the file count in a directory with extension filtering and recursive directory scan. Use 'DIR' in the filter string
to include directories in the result

=item C<CompressData($data, $dataSize, $compDataSize)>

Compress data (DEFLATE algorithm), memory must be MemFree()

=item C<DecompressData($compData, $compDataSize, $dataSize)>

Decompress data (DEFLATE algorithm), memory must be MemFree()

=item C<EncodeDataBase64($data, $dataSize, $outputSize)>

Encode data to Base64 string (includes NULL terminator), memory must be MemFree()

=item C<DecodeDataBase64($text, $outputSize)>

Decode Base64 string (expected NULL terminated), memory must be MemFree()

=item C<ComputeCRC32($data, $dataSize)>

Compute CRC32 hash code

=item C<ComputeMD5($data, $dataSize)>

Compute MD5 hash code, returns static int[4] (16 bytes)

=item C<ComputeSHA1($data, $dataSize)>

Compute SHA1 hash code, returns static int[5] (20 bytes)

=item C<ComputeSHA256($data, $dataSize)>

Compute SHA256 hash code, returns static int[8] (32 bytes)

=item C<LoadAutomationEventList($fileName)>

Load automation events list from file, NULL for empty list, capacity = MAX_AUTOMATION_EVENTS

=item C<UnloadAutomationEventList($list)>

Unload automation events list from file

=item C<ExportAutomationEventList($list, $fileName)>

Export automation events list as text file

=item C<SetAutomationEventList($list)>

Set automation event list to record to

=item C<SetAutomationEventBaseFrame($frame)>

Set automation event internal base frame to start recording

=item C<StartAutomationEventRecording()>

Start recording automation events (AutomationEventList must be set)

=item C<StopAutomationEventRecording()>

Stop recording automation events

=item C<PlayAutomationEvent($event)>

Play a recorded automation event

=item C<IsKeyPressed($key)>

Check if a key has been pressed once

=item C<IsKeyPressedRepeat($key)>

Check if a key has been pressed again

=item C<IsKeyDown($key)>

Check if a key is being pressed

=item C<IsKeyReleased($key)>

Check if a key has been released once

=item C<IsKeyUp($key)>

Check if a key is NOT being pressed

=item C<GetKeyPressed()>

Get key pressed (keycode), call it multiple times for keys queued, returns 0 when the queue is empty

=item C<GetCharPressed()>

Get char pressed (unicode), call it multiple times for chars queued, returns 0 when the queue is empty

=item C<GetKeyName($key)>

Get name of a QWERTY key on the current keyboard layout (eg returns string 'q' for KEY_A on an AZERTY keyboard)

=item C<SetExitKey($key)>

Set a custom key to exit program (default is ESC)

=item C<IsGamepadAvailable($gamepad)>

Check if a gamepad is available

=item C<GetGamepadName($gamepad)>

Get gamepad internal name id

=item C<IsGamepadButtonPressed($gamepad, $button)>

Check if a gamepad button has been pressed once

=item C<IsGamepadButtonDown($gamepad, $button)>

Check if a gamepad button is being pressed

=item C<IsGamepadButtonReleased($gamepad, $button)>

Check if a gamepad button has been released once

=item C<IsGamepadButtonUp($gamepad, $button)>

Check if a gamepad button is NOT being pressed

=item C<GetGamepadButtonPressed()>

Get the last gamepad button pressed

=item C<GetGamepadAxisCount($gamepad)>

Get axis count for a gamepad

=item C<GetGamepadAxisMovement($gamepad, $axis)>

Get movement value for a gamepad axis

=item C<SetGamepadMappings($mappings)>

Set internal gamepad mappings (SDL_GameControllerDB)

=item C<SetGamepadVibration($gamepad, $leftMotor, $rightMotor, $duration)>

Set gamepad vibration for both motors (duration in seconds)

=item C<IsMouseButtonPressed($button)>

Check if a mouse button has been pressed once

=item C<IsMouseButtonDown($button)>

Check if a mouse button is being pressed

=item C<IsMouseButtonReleased($button)>

Check if a mouse button has been released once

=item C<IsMouseButtonUp($button)>

Check if a mouse button is NOT being pressed

=item C<GetMouseX()>

Get mouse position X

=item C<GetMouseY()>

Get mouse position Y

=item C<GetMousePosition()>

Get mouse position XY

=item C<GetMouseDelta()>

Get mouse delta between frames

=item C<SetMousePosition($x, $y)>

Set mouse position XY

=item C<SetMouseOffset($offsetX, $offsetY)>

Set mouse offset

=item C<SetMouseScale($scaleX, $scaleY)>

Set mouse scaling

=item C<GetMouseWheelMove()>

Get mouse wheel movement for X or Y, whichever is larger

=item C<GetMouseWheelMoveV()>

Get mouse wheel movement for both X and Y

=item C<SetMouseCursor($cursor)>

Set mouse cursor

=item C<GetTouchX()>

Get touch position X for touch point 0 (relative to screen size)

=item C<GetTouchY()>

Get touch position Y for touch point 0 (relative to screen size)

=item C<GetTouchPosition($index)>

Get touch position XY for a touch point index (relative to screen size)

=item C<GetTouchPointId($index)>

Get touch point identifier for given index

=item C<GetTouchPointCount()>

Get number of touch points

=item C<SetGesturesEnabled($flags)>

Enable a set of gestures using flags

=item C<IsGestureDetected($gesture)>

Check if a gesture have been detected

=item C<GetGestureDetected()>

Get latest detected gesture

=item C<GetGestureHoldDuration()>

Get gesture hold time in seconds

=item C<GetGestureDragVector()>

Get gesture drag vector

=item C<GetGestureDragAngle()>

Get gesture drag angle

=item C<GetGesturePinchVector()>

Get gesture pinch delta

=item C<GetGesturePinchAngle()>

Get gesture pinch angle

=item C<UpdateCamera($camera, $mode)>

Update camera position for selected mode

=item C<UpdateCameraPro($camera, $movement, $rotation, $zoom)>

Update camera movement/rotation

=back

=cut

    sub _core() {
        state $done++ && return;
        _affix_and_export InitWindow               => [ Int, Int, Pointer [Void] ], Void;
        _affix_and_export CloseWindow              => [], Void;
        _affix_and_export WindowShouldClose        => [], Bool;
        _affix_and_export IsWindowReady            => [], Bool;
        _affix_and_export IsWindowFullscreen       => [], Bool;
        _affix_and_export IsWindowHidden           => [], Bool;
        _affix_and_export IsWindowMinimized        => [], Bool;
        _affix_and_export IsWindowMaximized        => [], Bool;
        _affix_and_export IsWindowFocused          => [], Bool;
        _affix_and_export IsWindowResized          => [], Bool;
        _affix_and_export IsWindowState            => [UInt], Bool;
        _affix_and_export SetWindowState           => [UInt], Void;
        _affix_and_export ClearWindowState         => [UInt], Void;
        _affix_and_export ToggleFullscreen         => [], Void;
        _affix_and_export ToggleBorderlessWindowed => [], Void;
        _affix_and_export MaximizeWindow           => [], Void;
        _affix_and_export MinimizeWindow           => [], Void;
        _affix_and_export RestoreWindow            => [], Void;
        _affix_and_export SetWindowIcon            => [ Image() ], Void;
        _affix_and_export SetWindowIcons           => [ Pointer [Void], Int ], Void;
        _affix_and_export SetWindowTitle           => [ Pointer [Void] ], Void;
        _affix_and_export SetWindowPosition        => [ Int, Int ], Void;
        _affix_and_export SetWindowMonitor         => [Int], Void;
        _affix_and_export SetWindowMinSize         => [ Int, Int ], Void;
        _affix_and_export SetWindowMaxSize         => [ Int, Int ], Void;
        _affix_and_export SetWindowSize            => [ Int, Int ], Void;
        _affix_and_export SetWindowOpacity         => [Float], Void;
        _affix_and_export SetWindowFocused         => [], Void;
        _affix_and_export GetWindowHandle          => [], Pointer [Void];
        _affix_and_export GetScreenWidth           => [], Int;
        _affix_and_export GetScreenHeight          => [], Int;
        _affix_and_export GetRenderWidth           => [], Int;
        _affix_and_export GetRenderHeight          => [], Int;
        _affix_and_export GetMonitorCount          => [], Int;
        _affix_and_export GetCurrentMonitor        => [], Int;
        _affix_and_export GetMonitorPosition       => [Int], Vector2();
        _affix_and_export GetMonitorWidth          => [Int], Int;
        _affix_and_export GetMonitorHeight         => [Int], Int;
        _affix_and_export GetMonitorPhysicalWidth  => [Int], Int;
        _affix_and_export GetMonitorPhysicalHeight => [Int], Int;
        _affix_and_export GetMonitorRefreshRate    => [Int], Int;
        _affix_and_export GetWindowPosition        => [], Vector2();
        _affix_and_export GetWindowScaleDPI        => [], Vector2();
        _affix_and_export GetMonitorName           => [Int], String;
        _affix_and_export SetClipboardText         => [ Pointer [Void] ], Void;
        _affix_and_export GetClipboardText         => [], String;
        _affix_and_export GetClipboardImage        => [], Image();
        _affix_and_export EnableEventWaiting       => [], Void;
        _affix_and_export DisableEventWaiting      => [], Void;
        _affix_and_export ShowCursor               => [], Void;
        _affix_and_export HideCursor               => [], Void;
        _affix_and_export IsCursorHidden           => [], Bool;
        _affix_and_export EnableCursor             => [], Void;
        _affix_and_export DisableCursor            => [], Void;
        _affix_and_export IsCursorOnScreen         => [], Bool;
        _affix_and_export ClearBackground          => [ Color() ], Void;
        _affix_and_export BeginDrawing             => [], Void;
        _affix_and_export EndDrawing               => [], Void;
        _affix_and_export BeginMode2D              => [ Camera2D() ], Void;
        _affix_and_export EndMode2D                => [], Void;
        _affix_and_export BeginMode3D              => [ Camera3D() ], Void;
        _affix_and_export EndMode3D                => [], Void;
        _affix_and_export BeginTextureMode         => [ RenderTexture2D() ], Void;
        _affix_and_export EndTextureMode           => [], Void;
        _affix_and_export BeginShaderMode          => [ Shader() ], Void;
        _affix_and_export EndShaderMode            => [], Void;
        _affix_and_export BeginBlendMode           => [Int], Void;
        _affix_and_export EndBlendMode             => [], Void;
        _affix_and_export BeginScissorMode         => [ Int, Int, Int, Int ], Void;
        _affix_and_export EndScissorMode           => [], Void;

        # VR functions wrapped manually above for Win64 ABI stability.
        _affix_and_export EndVrStereoMode         => [], Void;
        _affix_and_export LoadShader              => [ Pointer [Void], Pointer [Void] ], Shader();
        _affix_and_export LoadShaderFromMemory    => [ Pointer [Void], Pointer [Void] ], Shader();
        _affix_and_export IsShaderValid           => [ Shader() ], Bool;
        _affix_and_export GetShaderLocation       => [ Shader(), Pointer [Void] ], Int;
        _affix_and_export GetShaderLocationAttrib => [ Shader(), Pointer [Void] ], Int;
        _affix_and_export SetShaderValue          => [ Shader(), Int, Pointer [Void], Int ], Void;
        _affix_and_export SetShaderValueV         => [ Shader(), Int, Pointer [Void], Int, Int ], Void;
        _affix_and_export SetShaderValueMatrix    => [ Shader(), Int, Matrix() ],    Void;
        _affix_and_export SetShaderValueTexture   => [ Shader(), Int, Texture2D() ], Void;
        _affix_and_export UnloadShader            => [ Shader() ], Void;
        _affix_and_export GetScreenToWorldRay     => [ Vector2(), Camera() ], Ray();
        _affix_and_export GetScreenToWorldRayEx   => [ Vector2(), Camera(), Int, Int ], Ray();
        _affix_and_export GetWorldToScreen        => [ Vector3(), Camera() ], Vector2();
        _affix_and_export GetWorldToScreenEx      => [ Vector3(), Camera(), Int, Int ], Vector2();
        _affix_and_export GetWorldToScreen2D      => [ Vector2(), Camera2D() ], Vector2();
        _affix_and_export GetScreenToWorld2D      => [ Vector2(), Camera2D() ], Vector2();
        _affix_and_export GetCameraMatrix         => [ Camera() ],   Matrix();
        _affix_and_export GetCameraMatrix2D       => [ Camera2D() ], Matrix();
        _affix_and_export SetTargetFPS            => [Int], Void;
        _affix_and_export GetFrameTime            => [], Float;
        _affix_and_export GetTime                 => [], Double;
        _affix_and_export GetFPS                  => [], Int;
        _affix_and_export SwapScreenBuffer        => [], Void;
        _affix_and_export PollInputEvents         => [], Void;
        _affix_and_export WaitTime                => [Double], Void;
        _affix_and_export SetRandomSeed           => [UInt],   Void;
        _affix_and_export GetRandomValue          => [ Int, Int ], Int;
        _affix_and_export LoadRandomSequence      => [ UInt, Int, Int ], Pointer [Int];
        _affix_and_export UnloadRandomSequence    => [ Pointer [Void] ], Void;
        _affix_and_export TakeScreenshot          => [ Pointer [Void] ], Void;
        _affix_and_export SetConfigFlags          => [UInt], Void;
        _affix_and_export OpenURL                 => [ Pointer [Void] ], Void;
        _affix_and_export SetTraceLogLevel        => [Int], Void;

        # SKIPPED (varargs/va_list): void TraceLog(int logLevel, const char *text, ...)
        _affix_and_export SetTraceLogCallback     => [ TraceLogCallback() ], Void;
        _affix_and_export MemAlloc                => [UInt], Pointer [Void];
        _affix_and_export MemRealloc              => [ Pointer [Void], UInt ], Pointer [Void];
        _affix_and_export MemFree                 => [ Pointer [Void] ], Void;
        _affix_and_export LoadFileData            => [ Pointer [Void], Pointer [Void] ], Pointer [UChar];
        _affix_and_export UnloadFileData          => [ Pointer [Void] ], Void;
        _affix_and_export SaveFileData            => [ Pointer [Void], Pointer [Void], Int ], Bool;
        _affix_and_export ExportDataAsCode        => [ Pointer [Void], Int, Pointer [Void] ], Bool;
        _affix_and_export LoadFileText            => [ Pointer [Void] ], String;
        _affix_and_export UnloadFileText          => [ Pointer [Void] ], Void;
        _affix_and_export SaveFileText            => [ Pointer [Void], Pointer [Void] ], Bool;
        _affix_and_export SetLoadFileDataCallback => [ LoadFileDataCallback() ], Void;
        _affix_and_export SetSaveFileDataCallback => [ SaveFileDataCallback() ], Void;
        _affix_and_export SetLoadFileTextCallback => [ LoadFileTextCallback() ], Void;
        _affix_and_export SetSaveFileTextCallback => [ SaveFileTextCallback() ], Void;
        _affix_and_export FileRename              => [ Pointer [Void], Pointer [Void] ], Int;
        _affix_and_export FileRemove              => [ Pointer [Void] ], Int;
        _affix_and_export FileCopy                => [ Pointer [Void], Pointer [Void] ], Int;
        _affix_and_export FileMove                => [ Pointer [Void], Pointer [Void] ], Int;
        _affix_and_export FileTextReplace         => [ Pointer [Void], Pointer [Void], Pointer [Void] ], Int;
        _affix_and_export FileTextFindIndex       => [ Pointer [Void], Pointer [Void] ], Int;
        _affix_and_export FileExists              => [ Pointer [Void] ], Bool;
        _affix_and_export DirectoryExists         => [ Pointer [Void] ], Bool;
        _affix_and_export IsFileExtension         => [ Pointer [Void], Pointer [Void] ], Bool;
        _affix_and_export GetFileLength           => [ Pointer [Void] ], Int;
        _affix_and_export GetFileModTime          => [ Pointer [Void] ], Long;
        _affix_and_export GetFileExtension        => [ Pointer [Void] ], String;
        _affix_and_export GetFileName             => [ Pointer [Void] ], String;
        _affix_and_export GetFileNameWithoutExt   => [ Pointer [Void] ], String;
        _affix_and_export GetDirectoryPath        => [ Pointer [Void] ], String;
        _affix_and_export GetPrevDirectoryPath    => [ Pointer [Void] ], String;
        _affix_and_export GetWorkingDirectory     => [], String;
        _affix_and_export GetApplicationDirectory => [], String;
        _affix_and_export MakeDirectory           => [ Pointer [Void] ], Int;
        _affix_and_export ChangeDirectory         => [ Pointer [Void] ], Bool;
        _affix_and_export IsPathFile              => [ Pointer [Void] ], Bool;
        _affix_and_export IsFileNameValid         => [ Pointer [Void] ], Bool;
        affix( _raylib_lib_path(), [ 'LoadDirectoryFiles' => '_LoadDirectoryFiles' ], [String], FilePathList() ) or
            confess 'Failed to affix LoadDirectoryFiles';
        push @{ $EXPORT_TAGS{core} }, 'LoadDirectoryFiles';
        affix( _raylib_lib_path(), [ 'LoadDirectoryFilesEx' => '_LoadDirectoryFilesEx' ], [ String, String, Bool ], FilePathList() ) or
            confess 'Failed to affix LoadDirectoryFilesEx';
        push @{ $EXPORT_TAGS{core} }, 'LoadDirectoryFilesEx';
        affix( _raylib_lib_path(), [ 'UnloadDirectoryFiles' => '_UnloadDirectoryFiles' ], [ FilePathList() ], Void ) or
            confess 'Failed to affix UnloadDirectoryFiles';
        push @{ $EXPORT_TAGS{core} }, 'UnloadDirectoryFiles';
        _affix_and_export IsFileDropped => [], Bool;
        affix( _raylib_lib_path(), [ 'LoadDroppedFiles' => '_LoadDroppedFiles' ], [], FilePathList() ) or confess 'Failed to affix LoadDroppedFiles';
        push @{ $EXPORT_TAGS{core} }, 'LoadDroppedFiles';
        affix( _raylib_lib_path(), [ 'UnloadDroppedFiles' => '_UnloadDroppedFiles' ], [ FilePathList() ], Void ) or
            confess 'Failed to affix UnloadDroppedFiles';
        push @{ $EXPORT_TAGS{core} }, 'UnloadDroppedFiles';
        _affix_and_export GetDirectoryFileCount   => [ Pointer [Void] ], UInt;
        _affix_and_export GetDirectoryFileCountEx => [ Pointer [Void], Pointer [Void], Bool ], UInt;
        _affix_and_export CompressData            => [ Pointer [Void], Int, Pointer [Void] ], Pointer [UChar];
        _affix_and_export DecompressData          => [ Pointer [Void], Int, Pointer [Void] ], Pointer [UChar];
        _affix_and_export EncodeDataBase64        => [ Pointer [Void], Int, Pointer [Void] ], String;
        _affix_and_export DecodeDataBase64        => [ Pointer [Void], Pointer [Void] ], Pointer [UChar];
        _affix_and_export ComputeCRC32            => [ Pointer [Void], Int ], UInt;
        _affix_and_export ComputeMD5              => [ Pointer [Void], Int ], Pointer [UInt];
        _affix_and_export ComputeSHA1             => [ Pointer [Void], Int ], Pointer [UInt];
        _affix_and_export ComputeSHA256           => [ Pointer [Void], Int ], Pointer [UInt];

        # Automation functions wrapped manually above for Win64 ABI/pointer stability.
        _affix_and_export SetAutomationEventBaseFrame   => [Int], Void;
        _affix_and_export StartAutomationEventRecording => [], Void;
        _affix_and_export StopAutomationEventRecording  => [], Void;
        _affix_and_export IsKeyPressed                  => [Int], Bool;
        _affix_and_export IsKeyPressedRepeat            => [Int], Bool;
        _affix_and_export IsKeyDown                     => [Int], Bool;
        _affix_and_export IsKeyReleased                 => [Int], Bool;
        _affix_and_export IsKeyUp                       => [Int], Bool;
        _affix_and_export GetKeyPressed                 => [], Int;
        _affix_and_export GetCharPressed                => [], Int;
        _affix_and_export GetKeyName                    => [Int], String;
        _affix_and_export SetExitKey                    => [Int], Void;
        _affix_and_export IsGamepadAvailable            => [Int], Bool;
        _affix_and_export GetGamepadName                => [Int], String;
        _affix_and_export IsGamepadButtonPressed        => [ Int, Int ], Bool;
        _affix_and_export IsGamepadButtonDown           => [ Int, Int ], Bool;
        _affix_and_export IsGamepadButtonReleased       => [ Int, Int ], Bool;
        _affix_and_export IsGamepadButtonUp             => [ Int, Int ], Bool;
        _affix_and_export GetGamepadButtonPressed       => [], Int;
        _affix_and_export GetGamepadAxisCount           => [Int], Int;
        _affix_and_export GetGamepadAxisMovement        => [ Int, Int ], Float;
        _affix_and_export SetGamepadMappings            => [ Pointer [Void] ], Int;
        _affix_and_export SetGamepadVibration           => [ Int, Float, Float, Float ], Void;
        _affix_and_export IsMouseButtonPressed          => [Int], Bool;
        _affix_and_export IsMouseButtonDown             => [Int], Bool;
        _affix_and_export IsMouseButtonReleased         => [Int], Bool;
        _affix_and_export IsMouseButtonUp               => [Int], Bool;
        _affix_and_export GetMouseX                     => [], Int;
        _affix_and_export GetMouseY                     => [], Int;
        _affix_and_export GetMousePosition              => [], Vector2();
        _affix_and_export GetMouseDelta                 => [], Vector2();
        _affix_and_export SetMousePosition              => [ Int, Int ],     Void;
        _affix_and_export SetMouseOffset                => [ Int, Int ],     Void;
        _affix_and_export SetMouseScale                 => [ Float, Float ], Void;
        _affix_and_export GetMouseWheelMove             => [], Float;
        _affix_and_export GetMouseWheelMoveV            => [], Vector2();
        _affix_and_export SetMouseCursor                => [Int], Void;
        _affix_and_export GetTouchX                     => [], Int;
        _affix_and_export GetTouchY                     => [], Int;
        _affix_and_export GetTouchPosition              => [Int], Vector2();
        _affix_and_export GetTouchPointId               => [Int], Int;
        _affix_and_export GetTouchPointCount            => [], Int;
        _affix_and_export SetGesturesEnabled            => [UInt], Void;
        _affix_and_export IsGestureDetected             => [UInt], Bool;
        _affix_and_export GetGestureDetected            => [], Int;
        _affix_and_export GetGestureHoldDuration        => [], Float;
        _affix_and_export GetGestureDragVector          => [], Vector2();
        _affix_and_export GetGestureDragAngle           => [], Float;
        _affix_and_export GetGesturePinchVector         => [], Vector2();
        _affix_and_export GetGesturePinchAngle          => [], Float;
        affix( _raylib_lib_path(), [ 'UpdateCamera' => '_UpdateCamera' ], [ Pointer [ Camera3D() ], Int ], Void ) or
            confess 'Failed to affix UpdateCamera';
        push @{ $EXPORT_TAGS{core} }, 'UpdateCamera';
        affix( _raylib_lib_path(), [ 'UpdateCameraPro' => '_UpdateCameraPro' ], [ Pointer [ Camera3D() ], Vector3(), Vector3(), Float ], Void ) or
            confess 'Failed to affix UpdateCameraPro';
        push @{ $EXPORT_TAGS{core} }, 'UpdateCameraPro';
    }

=head2 C<:shapes>

Module: rshapes - Basic shapes drawing functions.

=over

=item C<SetShapesTexture($texture, $source)>

Set texture and rectangle to be used on shapes drawing

=item C<GetShapesTexture()>

Get texture that is used for shapes drawing

=item C<GetShapesTextureRectangle()>

Get texture source rectangle that is used for shapes drawing

=item C<DrawPixel($posX, $posY, $color)>

Draw a pixel using geometry [Can be slow, use with care]

=item C<DrawPixelV($position, $color)>

Draw a pixel using geometry (Vector version) [Can be slow, use with care]

=item C<DrawLine($startPosX, $startPosY, $endPosX, $endPosY, $color)>

Draw a line

=item C<DrawLineV($startPos, $endPos, $color)>

Draw a line (using gl lines)

=item C<DrawLineEx($startPos, $endPos, $thick, $color)>

Draw a line (using triangles/quads)

=item C<DrawLineStrip($points, $pointCount, $color)>

Draw lines sequence (using gl lines)

=item C<DrawLineBezier($startPos, $endPos, $thick, $color)>

Draw line segment cubic-bezier in-out interpolation

=item C<DrawLineDashed($startPos, $endPos, $dashSize, $spaceSize, $color)>

Draw a dashed line

=item C<DrawCircle($centerX, $centerY, $radius, $color)>

Draw a color-filled circle

=item C<DrawCircleV($center, $radius, $color)>

Draw a color-filled circle (Vector version)

=item C<DrawCircleGradient($center, $radius, $inner, $outer)>

Draw a gradient-filled circle

=item C<DrawCircleSector($center, $radius, $startAngle, $endAngle, $segments, $color)>

Draw a piece of a circle

=item C<DrawCircleSectorLines($center, $radius, $startAngle, $endAngle, $segments, $color)>

Draw circle sector outline

=item C<DrawCircleLines($centerX, $centerY, $radius, $color)>

Draw circle outline

=item C<DrawCircleLinesV($center, $radius, $color)>

Draw circle outline (Vector version)

=item C<DrawEllipse($centerX, $centerY, $radiusH, $radiusV, $color)>

Draw ellipse

=item C<DrawEllipseV($center, $radiusH, $radiusV, $color)>

Draw ellipse (Vector version)

=item C<DrawEllipseLines($centerX, $centerY, $radiusH, $radiusV, $color)>

Draw ellipse outline

=item C<DrawEllipseLinesV($center, $radiusH, $radiusV, $color)>

Draw ellipse outline (Vector version)

=item C<DrawRing($center, $innerRadius, $outerRadius, $startAngle, $endAngle, $segments, $color)>

Draw ring

=item C<DrawRingLines($center, $innerRadius, $outerRadius, $startAngle, $endAngle, $segments, $color)>

Draw ring outline

=item C<DrawRectangle($posX, $posY, $width, $height, $color)>

Draw a color-filled rectangle

=item C<DrawRectangleV($position, $size, $color)>

Draw a color-filled rectangle (Vector version)

=item C<DrawRectangleRec($rec, $color)>

Draw a color-filled rectangle

=item C<DrawRectanglePro($rec, $origin, $rotation, $color)>

Draw a color-filled rectangle with pro parameters

=item C<DrawRectangleGradientV($posX, $posY, $width, $height, $top, $bottom)>

Draw a vertical-gradient-filled rectangle

=item C<DrawRectangleGradientH($posX, $posY, $width, $height, $left, $right)>

Draw a horizontal-gradient-filled rectangle

=item C<DrawRectangleGradientEx($rec, $topLeft, $bottomLeft, $bottomRight, $topRight)>

Draw a gradient-filled rectangle with custom vertex colors

=item C<DrawRectangleLines($posX, $posY, $width, $height, $color)>

Draw rectangle outline

=item C<DrawRectangleLinesEx($rec, $lineThick, $color)>

Draw rectangle outline with extended parameters

=item C<DrawRectangleRounded($rec, $roundness, $segments, $color)>

Draw rectangle with rounded edges

=item C<DrawRectangleRoundedLines($rec, $roundness, $segments, $color)>

Draw rectangle lines with rounded edges

=item C<DrawRectangleRoundedLinesEx($rec, $roundness, $segments, $lineThick, $color)>

Draw rectangle with rounded edges outline

=item C<DrawTriangle($v1, $v2, $v3, $color)>

Draw a color-filled triangle (vertex in counter-clockwise order!)

=item C<DrawTriangleLines($v1, $v2, $v3, $color)>

Draw triangle outline (vertex in counter-clockwise order!)

=item C<DrawTriangleFan($points, $pointCount, $color)>

Draw a triangle fan defined by points (first vertex is the center)

=item C<DrawTriangleStrip($points, $pointCount, $color)>

Draw a triangle strip defined by points

=item C<DrawPoly($center, $sides, $radius, $rotation, $color)>

Draw a regular polygon (Vector version)

=item C<DrawPolyLines($center, $sides, $radius, $rotation, $color)>

Draw a polygon outline of n sides

=item C<DrawPolyLinesEx($center, $sides, $radius, $rotation, $lineThick, $color)>

Draw a polygon outline of n sides with extended parameters

=item C<DrawSplineLinear($points, $pointCount, $thick, $color)>

Draw spline: Linear, minimum 2 points

=item C<DrawSplineBasis($points, $pointCount, $thick, $color)>

Draw spline: B-Spline, minimum 4 points

=item C<DrawSplineCatmullRom($points, $pointCount, $thick, $color)>

Draw spline: Catmull-Rom, minimum 4 points

=item C<DrawSplineBezierQuadratic($points, $pointCount, $thick, $color)>

Draw spline: Quadratic Bezier, minimum 3 points (1 control point): [p1, c2, p3, c4...]

=item C<DrawSplineBezierCubic($points, $pointCount, $thick, $color)>

Draw spline: Cubic Bezier, minimum 4 points (2 control points): [p1, c2, c3, p4, c5, c6...]

=item C<DrawSplineSegmentLinear($p1, $p2, $thick, $color)>

Draw spline segment: Linear, 2 points

=item C<DrawSplineSegmentBasis($p1, $p2, $p3, $p4, $thick, $color)>

Draw spline segment: B-Spline, 4 points

=item C<DrawSplineSegmentCatmullRom($p1, $p2, $p3, $p4, $thick, $color)>

Draw spline segment: Catmull-Rom, 4 points

=item C<DrawSplineSegmentBezierQuadratic($p1, $c2, $p3, $thick, $color)>

Draw spline segment: Quadratic Bezier, 2 points, 1 control point

=item C<DrawSplineSegmentBezierCubic($p1, $c2, $c3, $p4, $thick, $color)>

Draw spline segment: Cubic Bezier, 2 points, 2 control points

=item C<GetSplinePointLinear($startPos, $endPos, $t)>

Get (evaluate) spline point: Linear

=item C<GetSplinePointBasis($p1, $p2, $p3, $p4, $t)>

Get (evaluate) spline point: B-Spline

=item C<GetSplinePointCatmullRom($p1, $p2, $p3, $p4, $t)>

Get (evaluate) spline point: Catmull-Rom

=item C<GetSplinePointBezierQuadratic($p1, $c2, $p3, $t)>

Get (evaluate) spline point: Quadratic Bezier

=item C<GetSplinePointBezierCubic($p1, $c2, $c3, $p4, $t)>

Get (evaluate) spline point: Cubic Bezier

=item C<CheckCollisionRecs($rec1, $rec2)>

Check collision between two rectangles

=item C<CheckCollisionCircles($center1, $radius1, $center2, $radius2)>

Check collision between two circles

=item C<CheckCollisionCircleRec($center, $radius, $rec)>

Check collision between circle and rectangle

=item C<CheckCollisionCircleLine($center, $radius, $p1, $p2)>

Check if circle collides with a line created betweeen two points [p1] and [p2]

=item C<CheckCollisionPointRec($point, $rec)>

Check if point is inside rectangle

=item C<CheckCollisionPointCircle($point, $center, $radius)>

Check if point is inside circle

=item C<CheckCollisionPointTriangle($point, $p1, $p2, $p3)>

Check if point is inside a triangle

=item C<CheckCollisionPointLine($point, $p1, $p2, $threshold)>

Check if point belongs to line created between two points [p1] and [p2] with defined margin in pixels [threshold]

=item C<CheckCollisionPointPoly($point, $points, $pointCount)>

Check if point is within a polygon described by array of vertices

=item C<CheckCollisionLines($startPos1, $endPos1, $startPos2, $endPos2, $collisionPoint)>

Check the collision between two lines defined by two points each, returns collision point by reference

=item C<GetCollisionRec($rec1, $rec2)>

Get collision rectangle for two rectangles collision

=back

=cut

    sub _shapes() {
        state $done++ && return;
        _affix_and_export SetShapesTexture                 => [ Texture2D(), Rectangle() ], Void;
        _affix_and_export GetShapesTexture                 => [], Texture2D();
        _affix_and_export GetShapesTextureRectangle        => [], Rectangle();
        _affix_and_export DrawPixel                        => [ Int, Int, Color() ], Void;
        _affix_and_export DrawPixelV                       => [ Vector2(), Color() ], Void;
        _affix_and_export DrawLine                         => [ Int, Int, Int, Int, Color() ], Void;
        _affix_and_export DrawLineV                        => [ Vector2(), Vector2(), Color() ], Void;
        _affix_and_export DrawLineEx                       => [ Vector2(), Vector2(), Float, Color() ], Void;
        _affix_and_export DrawLineStrip                    => [ Pointer [Void], Int, Color() ], Void;
        _affix_and_export DrawLineBezier                   => [ Vector2(), Vector2(), Float, Color() ], Void;
        _affix_and_export DrawLineDashed                   => [ Vector2(), Vector2(), Int, Int, Color() ], Void;
        _affix_and_export DrawCircle                       => [ Int, Int, Float, Color() ], Void;
        _affix_and_export DrawCircleV                      => [ Vector2(), Float, Color() ], Void;
        _affix_and_export DrawCircleGradient               => [ Vector2(), Float, Color(), Color() ], Void;
        _affix_and_export DrawCircleSector                 => [ Vector2(), Float, Float, Float, Int, Color() ], Void;
        _affix_and_export DrawCircleSectorLines            => [ Vector2(), Float, Float, Float, Int, Color() ], Void;
        _affix_and_export DrawCircleLines                  => [ Int, Int, Float, Color() ], Void;
        _affix_and_export DrawCircleLinesV                 => [ Vector2(), Float, Color() ], Void;
        _affix_and_export DrawEllipse                      => [ Int, Int, Float, Float, Color() ], Void;
        _affix_and_export DrawEllipseV                     => [ Vector2(), Float, Float, Color() ], Void;
        _affix_and_export DrawEllipseLines                 => [ Int, Int, Float, Float, Color() ], Void;
        _affix_and_export DrawEllipseLinesV                => [ Vector2(), Float, Float, Color() ], Void;
        _affix_and_export DrawRing                         => [ Vector2(), Float, Float, Float, Float, Int, Color() ], Void;
        _affix_and_export DrawRingLines                    => [ Vector2(), Float, Float, Float, Float, Int, Color() ], Void;
        _affix_and_export DrawRectangle                    => [ Int, Int, Int, Int, Color() ], Void;
        _affix_and_export DrawRectangleV                   => [ Vector2(), Vector2(), Color() ], Void;
        _affix_and_export DrawRectangleRec                 => [ Rectangle(), Color() ], Void;
        _affix_and_export DrawRectanglePro                 => [ Rectangle(), Vector2(), Float, Color() ], Void;
        _affix_and_export DrawRectangleGradientV           => [ Int, Int, Int, Int, Color(), Color() ], Void;
        _affix_and_export DrawRectangleGradientH           => [ Int, Int, Int, Int, Color(), Color() ], Void;
        _affix_and_export DrawRectangleGradientEx          => [ Rectangle(), Color(), Color(), Color(), Color() ], Void;
        _affix_and_export DrawRectangleLines               => [ Int, Int, Int, Int, Color() ], Void;
        _affix_and_export DrawRectangleLinesEx             => [ Rectangle(), Float, Color() ], Void;
        _affix_and_export DrawRectangleRounded             => [ Rectangle(), Float, Int, Color() ], Void;
        _affix_and_export DrawRectangleRoundedLines        => [ Rectangle(), Float, Int, Color() ], Void;
        _affix_and_export DrawRectangleRoundedLinesEx      => [ Rectangle(), Float, Int, Float, Color() ], Void;
        _affix_and_export DrawTriangle                     => [ Vector2(), Vector2(), Vector2(), Color() ], Void;
        _affix_and_export DrawTriangleLines                => [ Vector2(), Vector2(), Vector2(), Color() ], Void;
        _affix_and_export DrawTriangleFan                  => [ Pointer [Void], Int, Color() ], Void;
        _affix_and_export DrawTriangleStrip                => [ Pointer [Void], Int, Color() ], Void;
        _affix_and_export DrawPoly                         => [ Vector2(), Int, Float, Float, Color() ], Void;
        _affix_and_export DrawPolyLines                    => [ Vector2(), Int, Float, Float, Color() ], Void;
        _affix_and_export DrawPolyLinesEx                  => [ Vector2(), Int, Float, Float, Float, Color() ], Void;
        _affix_and_export DrawSplineLinear                 => [ Pointer [Void], Int, Float, Color() ], Void;
        _affix_and_export DrawSplineBasis                  => [ Pointer [Void], Int, Float, Color() ], Void;
        _affix_and_export DrawSplineCatmullRom             => [ Pointer [Void], Int, Float, Color() ], Void;
        _affix_and_export DrawSplineBezierQuadratic        => [ Pointer [Void], Int, Float, Color() ], Void;
        _affix_and_export DrawSplineBezierCubic            => [ Pointer [Void], Int, Float, Color() ], Void;
        _affix_and_export DrawSplineSegmentLinear          => [ Vector2(), Vector2(), Float, Color() ], Void;
        _affix_and_export DrawSplineSegmentBasis           => [ Vector2(), Vector2(), Vector2(), Vector2(), Float, Color() ], Void;
        _affix_and_export DrawSplineSegmentCatmullRom      => [ Vector2(), Vector2(), Vector2(), Vector2(), Float, Color() ], Void;
        _affix_and_export DrawSplineSegmentBezierQuadratic => [ Vector2(), Vector2(), Vector2(), Float, Color() ], Void;
        _affix_and_export DrawSplineSegmentBezierCubic     => [ Vector2(), Vector2(), Vector2(), Vector2(), Float, Color() ], Void;
        _affix_and_export GetSplinePointLinear             => [ Vector2(), Vector2(), Float ], Vector2();
        _affix_and_export GetSplinePointBasis              => [ Vector2(), Vector2(), Vector2(), Vector2(), Float ], Vector2();
        _affix_and_export GetSplinePointCatmullRom         => [ Vector2(), Vector2(), Vector2(), Vector2(), Float ], Vector2();
        _affix_and_export GetSplinePointBezierQuadratic    => [ Vector2(), Vector2(), Vector2(), Float ], Vector2();
        _affix_and_export GetSplinePointBezierCubic        => [ Vector2(), Vector2(), Vector2(), Vector2(), Float ], Vector2();
        _affix_and_export CheckCollisionRecs               => [ Rectangle(), Rectangle() ], Bool;
        _affix_and_export CheckCollisionCircles            => [ Vector2(), Float, Vector2(), Float ], Bool;
        _affix_and_export CheckCollisionCircleRec          => [ Vector2(), Float, Rectangle() ], Bool;
        _affix_and_export CheckCollisionCircleLine         => [ Vector2(), Float, Vector2(), Vector2() ], Bool;
        _affix_and_export CheckCollisionPointRec           => [ Vector2(), Rectangle() ], Bool;
        _affix_and_export CheckCollisionPointCircle        => [ Vector2(), Vector2(), Float ], Bool;
        _affix_and_export CheckCollisionPointTriangle      => [ Vector2(), Vector2(), Vector2(), Vector2() ], Bool;
        _affix_and_export CheckCollisionPointLine          => [ Vector2(), Vector2(), Vector2(), Int ], Bool;
        _affix_and_export CheckCollisionPointPoly          => [ Vector2(), Pointer [Void], Int ], Bool;
        _affix_and_export CheckCollisionLines              => [ Vector2(), Vector2(), Vector2(), Vector2(), Pointer [Void] ], Bool;
        _affix_and_export GetCollisionRec                  => [ Rectangle(), Rectangle() ], Rectangle();
    }

=head2 C<:textures>

Module: rtextures - Texture loading and drawing functions.

=over

=item C<LoadImage($fileName)>

Load image from file into CPU memory (RAM)

=item C<LoadImageRaw($fileName, $width, $height, $format, $headerSize)>

Load image from RAW file data

=item C<LoadImageAnim($fileName, $frames)>

Load image sequence from file (frames appended to image.data)

=item C<LoadImageAnimFromMemory($fileType, $fileData, $dataSize, $frames)>

Load image sequence from memory buffer

=item C<LoadImageFromMemory($fileType, $fileData, $dataSize)>

Load image from memory buffer, fileType refers to extension: i.e. '.png'

=item C<LoadImageFromTexture($texture)>

Load image from GPU texture data

=item C<LoadImageFromScreen()>

Load image from screen buffer and (screenshot)

=item C<IsImageValid($image)>

Check if an image is valid (data and parameters)

=item C<UnloadImage($image)>

Unload image from CPU memory (RAM)

=item C<ExportImage($image, $fileName)>

Export image data to file, returns true on success

=item C<ExportImageToMemory($image, $fileType, $fileSize)>

Export image to memory buffer, memory must be MemFree()

=item C<ExportImageAsCode($image, $fileName)>

Export image as code file defining an array of bytes, returns true on success

=item C<GenImageColor($width, $height, $color)>

Generate image: plain color

=item C<GenImageGradientLinear($width, $height, $direction, $start, $end)>

Generate image: linear gradient, direction in degrees [0..360], 0=Vertical gradient

=item C<GenImageGradientRadial($width, $height, $density, $inner, $outer)>

Generate image: radial gradient

=item C<GenImageGradientSquare($width, $height, $density, $inner, $outer)>

Generate image: square gradient

=item C<GenImageChecked($width, $height, $checksX, $checksY, $col1, $col2)>

Generate image: checked

=item C<GenImageWhiteNoise($width, $height, $factor)>

Generate image: white noise

=item C<GenImagePerlinNoise($width, $height, $offsetX, $offsetY, $scale)>

Generate image: perlin noise

=item C<GenImageCellular($width, $height, $tileSize)>

Generate image: cellular algorithm, bigger tileSize means bigger cells

=item C<GenImageText($width, $height, $text)>

Generate image: grayscale image from text data

=item C<ImageCopy($image)>

Create an image duplicate (useful for transformations)

=item C<ImageFromImage($image, $rec)>

Create an image from another image piece

=item C<ImageFromChannel($image, $selectedChannel)>

Create an image from a selected channel of another image (GRAYSCALE)

=item C<ImageText($text, $fontSize, $color)>

Create an image from text (default font)

=item C<ImageTextEx($font, $text, $fontSize, $spacing, $tint)>

Create an image from text (custom sprite font)

=item C<ImageFormat($image, $newFormat)>

Convert image data to desired format

=item C<ImageToPOT($image, $fill)>

Convert image to POT (power-of-two)

=item C<ImageCrop($image, $crop)>

Crop an image to a defined rectangle

=item C<ImageAlphaCrop($image, $threshold)>

Crop image depending on alpha value

=item C<ImageAlphaClear($image, $color, $threshold)>

Clear alpha channel to desired color

=item C<ImageAlphaMask($image, $alphaMask)>

Apply alpha mask to image

=item C<ImageAlphaPremultiply($image)>

Premultiply alpha channel

=item C<ImageBlurGaussian($image, $blurSize)>

Apply Gaussian blur using a box blur approximation

=item C<ImageKernelConvolution($image, $kernel, $kernelSize)>

Apply custom square convolution kernel to image

=item C<ImageResize($image, $newWidth, $newHeight)>

Resize image (Bicubic scaling algorithm)

=item C<ImageResizeNN($image, $newWidth, $newHeight)>

Resize image (Nearest-Neighbor scaling algorithm)

=item C<ImageResizeCanvas($image, $newWidth, $newHeight, $offsetX, $offsetY, $fill)>

Resize canvas and fill with color

=item C<ImageMipmaps($image)>

Compute all mipmap levels for a provided image

=item C<ImageDither($image, $rBpp, $gBpp, $bBpp, $aBpp)>

Dither image data to 16bpp or lower (Floyd-Steinberg dithering)

=item C<ImageFlipVertical($image)>

Flip image vertically

=item C<ImageFlipHorizontal($image)>

Flip image horizontally

=item C<ImageRotate($image, $degrees)>

Rotate image by input angle in degrees (-359 to 359)

=item C<ImageRotateCW($image)>

Rotate image clockwise 90deg

=item C<ImageRotateCCW($image)>

Rotate image counter-clockwise 90deg

=item C<ImageColorTint($image, $color)>

Modify image color: tint

=item C<ImageColorInvert($image)>

Modify image color: invert

=item C<ImageColorGrayscale($image)>

Modify image color: grayscale

=item C<ImageColorContrast($image, $contrast)>

Modify image color: contrast (-100 to 100)

=item C<ImageColorBrightness($image, $brightness)>

Modify image color: brightness (-255 to 255)

=item C<ImageColorReplace($image, $color, $replace)>

Modify image color: replace color

=item C<LoadImageColors($image)>

Load color data from image as a Color array (RGBA - 32bit)

=item C<LoadImagePalette($image, $maxPaletteSize, $colorCount)>

Load colors palette from image as a Color array (RGBA - 32bit)

=item C<UnloadImageColors($colors)>

Unload color data loaded with LoadImageColors()

=item C<UnloadImagePalette($colors)>

Unload colors palette loaded with LoadImagePalette()

=item C<GetImageAlphaBorder($image, $threshold)>

Get image alpha border rectangle

=item C<GetImageColor($image, $x, $y)>

Get image pixel color at (x, y) position

=item C<ImageClearBackground($dst, $color)>

Clear image background with given color

=item C<ImageDrawPixel($dst, $posX, $posY, $color)>

Draw pixel within an image

=item C<ImageDrawPixelV($dst, $position, $color)>

Draw pixel within an image (Vector version)

=item C<ImageDrawLine($dst, $startPosX, $startPosY, $endPosX, $endPosY, $color)>

Draw line within an image

=item C<ImageDrawLineV($dst, $start, $end, $color)>

Draw line within an image (Vector version)

=item C<ImageDrawLineEx($dst, $start, $end, $thick, $color)>

Draw a line defining thickness within an image

=item C<ImageDrawCircle($dst, $centerX, $centerY, $radius, $color)>

Draw a filled circle within an image

=item C<ImageDrawCircleV($dst, $center, $radius, $color)>

Draw a filled circle within an image (Vector version)

=item C<ImageDrawCircleLines($dst, $centerX, $centerY, $radius, $color)>

Draw circle outline within an image

=item C<ImageDrawCircleLinesV($dst, $center, $radius, $color)>

Draw circle outline within an image (Vector version)

=item C<ImageDrawRectangle($dst, $posX, $posY, $width, $height, $color)>

Draw rectangle within an image

=item C<ImageDrawRectangleV($dst, $position, $size, $color)>

Draw rectangle within an image (Vector version)

=item C<ImageDrawRectangleRec($dst, $rec, $color)>

Draw rectangle within an image

=item C<ImageDrawRectangleLines($dst, $rec, $thick, $color)>

Draw rectangle lines within an image

=item C<ImageDrawTriangle($dst, $v1, $v2, $v3, $color)>

Draw triangle within an image

=item C<ImageDrawTriangleGradient($dst, $v1, $v2, $v3, $c1, $c2, $c3)>

Draw triangle with interpolated colors within an image

=item C<ImageDrawTriangleLines($dst, $v1, $v2, $v3, $color)>

Draw triangle outline within an image

=item C<ImageDrawTriangleFan($dst, $points, $pointCount, $color)>

Draw a triangle fan defined by points within an image (first vertex is the center)

=item C<ImageDrawTriangleStrip($dst, $points, $pointCount, $color)>

Draw a triangle strip defined by points within an image

=item C<ImageDrawText($dst, $text, $posX, $posY, $fontSize, $color)>

Draw text (using default font) within an image (destination)

=item C<ImageDrawTextEx($dst, $font, $text, $position, $fontSize, $spacing, $tint)>

Draw text (custom sprite font) within an image (destination)

=item C<LoadTexture($fileName)>

Load texture from file into GPU memory (VRAM)

=item C<LoadTextureFromImage($image)>

Load texture from image data

=item C<LoadTextureCubemap($image, $layout)>

Load cubemap from image, multiple image cubemap layouts supported

=item C<LoadRenderTexture($width, $height)>

Load texture for rendering (framebuffer)

=item C<IsTextureValid($texture)>

Check if a texture is valid (loaded in GPU)

=item C<UnloadTexture($texture)>

Unload texture from GPU memory (VRAM)

=item C<IsRenderTextureValid($target)>

Check if a render texture is valid (loaded in GPU)

=item C<UnloadRenderTexture($target)>

Unload render texture from GPU memory (VRAM)

=item C<UpdateTexture($texture, $pixels)>

Update GPU texture with new data (pixels should be able to fill texture)

=item C<UpdateTextureRec($texture, $rec, $pixels)>

Update GPU texture rectangle with new data (pixels and rec should fit in texture)

=item C<GenTextureMipmaps($texture)>

Generate GPU mipmaps for a texture

=item C<SetTextureFilter($texture, $filter)>

Set texture scaling filter mode

=item C<SetTextureWrap($texture, $wrap)>

Set texture wrapping mode

=item C<DrawTexture($texture, $posX, $posY, $tint)>

Draw a Texture2D

=item C<DrawTextureV($texture, $position, $tint)>

Draw a Texture2D with position defined as Vector2

=item C<DrawTextureEx($texture, $position, $rotation, $scale, $tint)>

Draw a Texture2D with extended parameters

=item C<DrawTextureRec($texture, $source, $position, $tint)>

Draw a part of a texture defined by a rectangle

=item C<DrawTexturePro($texture, $source, $dest, $origin, $rotation, $tint)>

Draw a part of a texture defined by a rectangle with 'pro' parameters

=item C<DrawTextureNPatch($texture, $nPatchInfo, $dest, $origin, $rotation, $tint)>

Draws a texture (or part of it) that stretches or shrinks nicely

=item C<ColorIsEqual($col1, $col2)>

Check if two colors are equal

=item C<Fade($color, $alpha)>

Get color with alpha applied, alpha goes from 0.0f to 1.0f

=item C<ColorToInt($color)>

Get hexadecimal value for a Color (0xRRGGBBAA)

=item C<ColorNormalize($color)>

Get Color normalized as float [0..1]

=item C<ColorFromNormalized($normalized)>

Get Color from normalized values [0..1]

=item C<ColorToHSV($color)>

Get HSV values for a Color, hue [0..360], saturation/value [0..1]

=item C<ColorFromHSV($hue, $saturation, $value)>

Get a Color from HSV values, hue [0..360], saturation/value [0..1]

=item C<ColorTint($color, $tint)>

Get color multiplied with another color

=item C<ColorBrightness($color, $factor)>

Get color with brightness correction, brightness factor goes from -1.0f to 1.0f

=item C<ColorContrast($color, $contrast)>

Get color with contrast correction, contrast values between -1.0f and 1.0f

=item C<ColorAlpha($color, $alpha)>

Get color with alpha applied, alpha goes from 0.0f to 1.0f

=item C<ColorAlphaBlend($dst, $src, $tint)>

Get src alpha-blended into dst color with tint

=item C<ColorLerp($color1, $color2, $factor)>

Get color lerp interpolation between two colors, factor [0.0f..1.0f]

=item C<GetColor($hexValue)>

Get Color structure from hexadecimal value

=item C<GetPixelColor($srcPtr, $format)>

Get Color from a source pixel pointer of certain format

=item C<SetPixelColor($dstPtr, $color, $format)>

Set color formatted into destination pixel pointer

=item C<GetPixelDataSize($width, $height, $format)>

Get pixel data size in bytes for certain format

=back

=cut

    sub _textures() {
        state $done++ && return;
        _affix_and_export LoadImage                 => [ Pointer [Void] ], Image();
        _affix_and_export LoadImageRaw              => [ Pointer [Void], Int, Int, Int, Int ], Image();
        _affix_and_export LoadImageAnim             => [ Pointer [Void], Pointer [Void] ], Image();
        _affix_and_export LoadImageAnimFromMemory   => [ Pointer [Void], Pointer [Void], Int, Pointer [Void] ], Image();
        _affix_and_export LoadImageFromMemory       => [ Pointer [Void], Pointer [Void], Int ], Image();
        _affix_and_export LoadImageFromTexture      => [ Texture2D() ], Image();
        _affix_and_export LoadImageFromScreen       => [], Image();
        _affix_and_export IsImageValid              => [ Image() ], Bool;
        _affix_and_export UnloadImage               => [ Image() ], Void;
        _affix_and_export ExportImage               => [ Image(), Pointer [Void] ], Bool;
        _affix_and_export ExportImageToMemory       => [ Image(), Pointer [Void], Pointer [Void] ], Pointer [UChar];
        _affix_and_export ExportImageAsCode         => [ Image(), Pointer [Void] ], Bool;
        _affix_and_export GenImageColor             => [ Int, Int, Color() ], Image();
        _affix_and_export GenImageGradientLinear    => [ Int, Int, Int, Color(), Color() ],   Image();
        _affix_and_export GenImageGradientRadial    => [ Int, Int, Float, Color(), Color() ], Image();
        _affix_and_export GenImageGradientSquare    => [ Int, Int, Float, Color(), Color() ], Image();
        _affix_and_export GenImageChecked           => [ Int, Int, Int, Int, Color(), Color() ], Image();
        _affix_and_export GenImageWhiteNoise        => [ Int, Int, Float ], Image();
        _affix_and_export GenImagePerlinNoise       => [ Int, Int, Int, Int, Float ], Image();
        _affix_and_export GenImageCellular          => [ Int, Int, Int ], Image();
        _affix_and_export GenImageText              => [ Int, Int, Pointer [Void] ], Image();
        _affix_and_export ImageCopy                 => [ Image() ], Image();
        _affix_and_export ImageFromImage            => [ Image(), Rectangle() ], Image();
        _affix_and_export ImageFromChannel          => [ Image(), Int ], Image();
        _affix_and_export ImageText                 => [ Pointer [Void], Int, Color() ], Image();
        _affix_and_export ImageTextEx               => [ Font(), Pointer [Void], Float, Float, Color() ], Image();
        _affix_and_export ImageFormat               => [ Pointer [Void], Int ], Void;
        _affix_and_export ImageToPOT                => [ Pointer [Void], Color() ],     Void;
        _affix_and_export ImageCrop                 => [ Pointer [Void], Rectangle() ], Void;
        _affix_and_export ImageAlphaCrop            => [ Pointer [Void], Float ], Void;
        _affix_and_export ImageAlphaClear           => [ Pointer [Void], Color(), Float ], Void;
        _affix_and_export ImageAlphaMask            => [ Pointer [Void], Image() ], Void;
        _affix_and_export ImageAlphaPremultiply     => [ Pointer [Void] ], Void;
        _affix_and_export ImageBlurGaussian         => [ Pointer [Void], Int ], Void;
        _affix_and_export ImageKernelConvolution    => [ Pointer [Void], Pointer [Void], Int ], Void;
        _affix_and_export ImageResize               => [ Pointer [Void], Int, Int ], Void;
        _affix_and_export ImageResizeNN             => [ Pointer [Void], Int, Int ], Void;
        _affix_and_export ImageResizeCanvas         => [ Pointer [Void], Int, Int, Int, Int, Color() ], Void;
        _affix_and_export ImageMipmaps              => [ Pointer [Void] ], Void;
        _affix_and_export ImageDither               => [ Pointer [Void], Int, Int, Int, Int ], Void;
        _affix_and_export ImageFlipVertical         => [ Pointer [Void] ], Void;
        _affix_and_export ImageFlipHorizontal       => [ Pointer [Void] ], Void;
        _affix_and_export ImageRotate               => [ Pointer [Void], Int ], Void;
        _affix_and_export ImageRotateCW             => [ Pointer [Void] ], Void;
        _affix_and_export ImageRotateCCW            => [ Pointer [Void] ], Void;
        _affix_and_export ImageColorTint            => [ Pointer [Void], Color() ], Void;
        _affix_and_export ImageColorInvert          => [ Pointer [Void] ], Void;
        _affix_and_export ImageColorGrayscale       => [ Pointer [Void] ], Void;
        _affix_and_export ImageColorContrast        => [ Pointer [Void], Float ], Void;
        _affix_and_export ImageColorBrightness      => [ Pointer [Void], Int ],   Void;
        _affix_and_export ImageColorReplace         => [ Pointer [Void], Color(), Color() ], Void;
        _affix_and_export LoadImageColors           => [ Image() ], Pointer [ Color() ];
        _affix_and_export LoadImagePalette          => [ Image(), Int, Pointer [Void] ], Pointer [ Color() ];
        _affix_and_export UnloadImageColors         => [ Pointer [Void] ], Void;
        _affix_and_export UnloadImagePalette        => [ Pointer [Void] ], Void;
        _affix_and_export GetImageAlphaBorder       => [ Image(), Float ], Rectangle();
        _affix_and_export GetImageColor             => [ Image(), Int, Int ], Color();
        _affix_and_export ImageClearBackground      => [ Pointer [Void], Color() ], Void;
        _affix_and_export ImageDrawPixel            => [ Pointer [Void], Int, Int, Color() ], Void;
        _affix_and_export ImageDrawPixelV           => [ Pointer [Void], Vector2(), Color() ], Void;
        _affix_and_export ImageDrawLine             => [ Pointer [Void], Int, Int, Int, Int, Color() ], Void;
        _affix_and_export ImageDrawLineV            => [ Pointer [Void], Vector2(), Vector2(), Color() ], Void;
        _affix_and_export ImageDrawLineEx           => [ Pointer [Void], Vector2(), Vector2(), Int, Color() ], Void;
        _affix_and_export ImageDrawCircle           => [ Pointer [Void], Int, Int, Int, Color() ], Void;
        _affix_and_export ImageDrawCircleV          => [ Pointer [Void], Vector2(), Int, Color() ], Void;
        _affix_and_export ImageDrawCircleLines      => [ Pointer [Void], Int, Int, Int, Color() ], Void;
        _affix_and_export ImageDrawCircleLinesV     => [ Pointer [Void], Vector2(), Int, Color() ], Void;
        _affix_and_export ImageDrawRectangle        => [ Pointer [Void], Int, Int, Int, Int, Color() ], Void;
        _affix_and_export ImageDrawRectangleV       => [ Pointer [Void], Vector2(), Vector2(), Color() ], Void;
        _affix_and_export ImageDrawRectangleRec     => [ Pointer [Void], Rectangle(), Color() ], Void;
        _affix_and_export ImageDrawRectangleLines   => [ Pointer [Void], Rectangle(), Int, Color() ], Void;
        _affix_and_export ImageDrawTriangle         => [ Pointer [Void], Vector2(), Vector2(), Vector2(), Color() ], Void;
        _affix_and_export ImageDrawTriangleGradient => [ Pointer [Void], Vector2(), Vector2(), Vector2(), Color(), Color(), Color() ], Void;
        _affix_and_export ImageDrawTriangleLines    => [ Pointer [Void], Vector2(), Vector2(), Vector2(), Color() ], Void;
        _affix_and_export ImageDrawTriangleFan      => [ Pointer [Void], Pointer [Void], Int, Color() ], Void;
        _affix_and_export ImageDrawTriangleStrip    => [ Pointer [Void], Pointer [Void], Int, Color() ], Void;
        _affix_and_export ImageDrawText             => [ Pointer [Void], Pointer [Void], Int, Int, Int, Color() ], Void;
        _affix_and_export ImageDrawTextEx           => [ Pointer [Void], Font(), Pointer [Void], Vector2(), Float, Float, Color() ], Void;
        _affix_and_export LoadTexture               => [ Pointer [Void] ], Texture2D();
        _affix_and_export LoadTextureFromImage      => [ Image() ], Texture2D();
        _affix_and_export LoadTextureCubemap        => [ Image(), Int ], TextureCubemap();
        _affix_and_export LoadRenderTexture         => [ Int, Int ], RenderTexture2D();
        _affix_and_export IsTextureValid            => [ Texture2D() ],       Bool;
        _affix_and_export UnloadTexture             => [ Texture2D() ],       Void;
        _affix_and_export IsRenderTextureValid      => [ RenderTexture2D() ], Bool;
        _affix_and_export UnloadRenderTexture       => [ RenderTexture2D() ], Void;
        _affix_and_export UpdateTexture             => [ Texture2D(), Pointer [Void] ], Void;
        _affix_and_export UpdateTextureRec          => [ Texture2D(), Rectangle(), Pointer [Void] ], Void;
        _affix_and_export GenTextureMipmaps         => [ Pointer [Void] ], Void;
        _affix_and_export SetTextureFilter          => [ Texture2D(), Int ], Void;
        _affix_and_export SetTextureWrap            => [ Texture2D(), Int ], Void;
        _affix_and_export DrawTexture               => [ Texture2D(), Int, Int, Color() ], Void;
        _affix_and_export DrawTextureV              => [ Texture2D(), Vector2(), Color() ], Void;
        _affix_and_export DrawTextureEx             => [ Texture2D(), Vector2(), Float, Float, Color() ], Void;
        _affix_and_export DrawTextureRec            => [ Texture2D(), Rectangle(), Vector2(), Color() ], Void;
        _affix_and_export DrawTexturePro            => [ Texture2D(), Rectangle(), Rectangle(), Vector2(), Float, Color() ],  Void;
        _affix_and_export DrawTextureNPatch         => [ Texture2D(), NPatchInfo(), Rectangle(), Vector2(), Float, Color() ], Void;
        _affix_and_export ColorIsEqual              => [ Color(), Color() ], Bool;
        _affix_and_export Fade                      => [ Color(), Float ], Color();
        _affix_and_export ColorToInt                => [ Color() ],   Int;
        _affix_and_export ColorNormalize            => [ Color() ],   Vector4();
        _affix_and_export ColorFromNormalized       => [ Vector4() ], Color();
        _affix_and_export ColorToHSV                => [ Color() ],   Vector3();
        _affix_and_export ColorFromHSV              => [ Float, Float, Float ], Color();
        _affix_and_export ColorTint                 => [ Color(), Color() ], Color();
        _affix_and_export ColorBrightness           => [ Color(), Float ], Color();
        _affix_and_export ColorContrast             => [ Color(), Float ], Color();
        _affix_and_export ColorAlpha                => [ Color(), Float ], Color();
        _affix_and_export ColorAlphaBlend           => [ Color(), Color(), Color() ], Color();
        _affix_and_export ColorLerp                 => [ Color(), Color(), Float ], Color();
        _affix_and_export GetColor                  => [UInt], Color();
        _affix_and_export GetPixelColor             => [ Pointer [Void], Int ], Color();
        _affix_and_export SetPixelColor             => [ Pointer [Void], Color(), Int ], Void;
        _affix_and_export GetPixelDataSize          => [ Int, Int, Int ], Int;
    }

=head2 C<:text>

Module: rtext - Font loading and text drawing functions.

=over

=item C<GetFontDefault()>

Get the default Font

=item C<LoadFont($fileName)>

Load font from file into GPU memory (VRAM)

=item C<LoadFontEx($fileName, $fontSize, $codepoints, $codepointCount)>

Load font from file with extended parameters, use NULL for codepoints and 0 for codepointCount to load the default
character set, font size is provided in pixels height

=item C<LoadFontFromImage($image, $key, $firstChar)>

Load font from Image (XNA style)

=item C<LoadFontFromMemory($fileType, $fileData, $dataSize, $fontSize, $codepoints, $codepointCount)>

Load font from memory buffer, fileType refers to extension: i.e. '.ttf'

=item C<IsFontValid($font)>

Check if a font is valid (font data loaded, WARNING: GPU texture not checked)

=item C<LoadFontData($fileData, $dataSize, $fontSize, $codepoints, $codepointCount, $type, $glyphCount)>

Load font data for further use

=item C<GenImageFontAtlas($glyphs, $glyphRecs, $glyphCount, $fontSize, $padding, $packMethod)>

Generate image font atlas using chars info

=item C<UnloadFontData($glyphs, $glyphCount)>

Unload font chars info data (RAM)

=item C<UnloadFont($font)>

Unload font from GPU memory (VRAM)

=item C<ExportFontAsCode($font, $fileName)>

Export font as code file, returns true on success

=item C<DrawFPS($posX, $posY)>

Draw current FPS

=item C<DrawText($text, $posX, $posY, $fontSize, $color)>

Draw text (using default font)

=item C<DrawTextEx($font, $text, $position, $fontSize, $spacing, $tint)>

Draw text using font and additional parameters

=item C<DrawTextPro($font, $text, $position, $origin, $rotation, $fontSize, $spacing, $tint)>

Draw text using Font and pro parameters (rotation)

=item C<DrawTextCodepoint($font, $codepoint, $position, $fontSize, $tint)>

Draw one character (codepoint)

=item C<DrawTextCodepoints($font, $codepoints, $codepointCount, $position, $fontSize, $spacing, $tint)>

Draw multiple character (codepoint)

=item C<SetTextLineSpacing($spacing)>

Set vertical line spacing when drawing with line-breaks

=item C<MeasureText($text, $fontSize)>

Measure string width for default font

=item C<MeasureTextEx($font, $text, $fontSize, $spacing)>

Measure string size for Font

=item C<MeasureTextCodepoints($font, $codepoints, $length, $fontSize, $spacing)>

Measure string size for an existing array of codepoints for Font

=item C<GetGlyphIndex($font, $codepoint)>

Get glyph index position in font for a codepoint (unicode character), fallback to '?' if not found

=item C<GetGlyphInfo($font, $codepoint)>

Get glyph font info data for a codepoint (unicode character), fallback to '?' if not found

=item C<GetGlyphAtlasRec($font, $codepoint)>

Get glyph rectangle in font atlas for a codepoint (unicode character), fallback to '?' if not found

=item C<LoadUTF8($codepoints, $length)>

Load UTF-8 text encoded from codepoints array

=item C<UnloadUTF8($text)>

Unload UTF-8 text encoded from codepoints array

=item C<LoadCodepoints($text, $count)>

Load all codepoints from a UTF-8 text string, codepoints count returned by parameter

=item C<UnloadCodepoints($codepoints)>

Unload codepoints data from memory

=item C<GetCodepointCount($text)>

Get total number of codepoints in a UTF-8 encoded string

=item C<GetCodepoint($text, $codepointSize)>

Get next codepoint in a UTF-8 encoded string, 0x3f('?') is returned on failure

=item C<GetCodepointNext($text, $codepointSize)>

Get next codepoint in a UTF-8 encoded string, 0x3f('?') is returned on failure

=item C<GetCodepointPrevious($text, $codepointSize)>

Get previous codepoint in a UTF-8 encoded string, 0x3f('?') is returned on failure

=item C<CodepointToUTF8($codepoint, $utf8Size)>

Encode one codepoint into UTF-8 byte array (array length returned as parameter)

=item C<LoadTextLines($text, $count)>

Load text as separate lines ('\n')

=item C<UnloadTextLines($text, $lineCount)>

Unload text lines

=item C<TextCopy($dst, $src)>

Copy one string to another, returns bytes copied

=item C<TextIsEqual($text1, $text2)>

Check if two text string are equal

=item C<TextLength($text)>

Get text length, checks for '\0' ending

=item C<TextFormat($text, $arg1)>

Text formatting with variables (sprintf() style)

=item C<TextSubtext($text, $position, $length)>

Get a piece of a text string

=item C<TextRemoveSpaces($text)>

Remove text spaces, concat words

=item C<GetTextBetween($text, $begin, $end)>

Get text between two strings

=item C<TextReplace($text, $search, $replacement)>

Replace text string with new string

=item C<TextReplaceAlloc($text, $search, $replacement)>

Replace text string with new string, memory must be MemFree()

=item C<TextReplaceBetween($text, $begin, $end, $replacement)>

Replace text between two specific strings

=item C<TextReplaceBetweenAlloc($text, $begin, $end, $replacement)>

Replace text between two specific strings, memory must be MemFree()

=item C<TextInsert($text, $insert, $position)>

Insert text in a defined byte position

=item C<TextInsertAlloc($text, $insert, $position)>

Insert text in a defined byte position, memory must be MemFree()

=item C<TextJoin($textList, $count, $delimiter)>

Join text strings with delimiter

=item C<TextSplit($text, $delimiter, $count)>

Split text into multiple strings, using MAX_TEXTSPLIT_COUNT static strings

=item C<TextAppend($text, $append, $position)>

Append text at specific position and move cursor

=item C<TextFindIndex($text, $search)>

Find first text occurrence within a string, -1 if not found

=item C<TextToUpper($text)>

Get upper case version of provided string

=item C<TextToLower($text)>

Get lower case version of provided string

=item C<TextToPascal($text)>

Get Pascal case notation version of provided string

=item C<TextToSnake($text)>

Get Snake case notation version of provided string

=item C<TextToCamel($text)>

Get Camel case notation version of provided string

=item C<TextToInteger($text)>

Get integer value from text

=item C<TextToFloat($text)>

Get float value from text

=back

=cut

    sub _text() {
        state $done++ && return;
        _affix_and_export GetFontDefault        => [], Font();
        _affix_and_export LoadFont              => [ Pointer [Void] ], Font();
        _affix_and_export LoadFontEx            => [ Pointer [Void], Int, Pointer [Void], Int ], Font();
        _affix_and_export LoadFontFromImage     => [ Image(), Color(), Int ], Font();
        _affix_and_export LoadFontFromMemory    => [ Pointer [Void], Pointer [Void], Int, Int, Pointer [Void], Int ], Font();
        _affix_and_export IsFontValid           => [ Font() ], Bool;
        _affix_and_export LoadFontData          => [ Pointer [Void], Int, Int, Pointer [Void], Int, Int, Pointer [Void] ], Pointer [ GlyphInfo() ];
        _affix_and_export GenImageFontAtlas     => [ Pointer [Void], Pointer [Void], Int, Int, Int, Int ], Image();
        _affix_and_export UnloadFontData        => [ Pointer [Void], Int ], Void;
        _affix_and_export UnloadFont            => [ Font() ], Void;
        _affix_and_export ExportFontAsCode      => [ Font(), Pointer [Void] ], Bool;
        _affix_and_export DrawFPS               => [ Int, Int ], Void;
        _affix_and_export DrawText              => [ Pointer [Void], Int, Int, Int, Color() ], Void;
        _affix_and_export DrawTextEx            => [ Font(), Pointer [Void], Vector2(), Float, Float, Color() ], Void;
        _affix_and_export DrawTextPro           => [ Font(), Pointer [Void], Vector2(), Vector2(), Float, Float, Float, Color() ], Void;
        _affix_and_export DrawTextCodepoint     => [ Font(), Int, Vector2(), Float, Color() ], Void;
        _affix_and_export DrawTextCodepoints    => [ Font(), Pointer [Void], Int, Vector2(), Float, Float, Color() ], Void;
        _affix_and_export SetTextLineSpacing    => [Int], Void;
        _affix_and_export MeasureText           => [ Pointer [Void], Int ], Int;
        _affix_and_export MeasureTextEx         => [ Font(), Pointer [Void], Float, Float ], Vector2();
        _affix_and_export MeasureTextCodepoints => [ Font(), Pointer [Void], Int, Float, Float ], Vector2();
        _affix_and_export GetGlyphIndex         => [ Font(), Int ], Int;
        _affix_and_export GetGlyphInfo          => [ Font(), Int ], GlyphInfo();
        _affix_and_export GetGlyphAtlasRec      => [ Font(), Int ], Rectangle();
        _affix_and_export LoadUTF8              => [ Pointer [Void], Int ], String;
        _affix_and_export UnloadUTF8            => [ Pointer [Void] ], Void;
        _affix_and_export LoadCodepoints        => [ Pointer [Void], Pointer [Void] ], Pointer [Int];
        _affix_and_export UnloadCodepoints      => [ Pointer [Void] ], Void;
        _affix_and_export GetCodepointCount     => [ Pointer [Void] ], Int;
        _affix_and_export GetCodepoint          => [ Pointer [Void], Pointer [Void] ], Int;
        _affix_and_export GetCodepointNext      => [ Pointer [Void], Pointer [Void] ], Int;
        _affix_and_export GetCodepointPrevious  => [ Pointer [Void], Pointer [Void] ], Int;
        _affix_and_export CodepointToUTF8       => [ Int, Pointer [Void] ], String;
        _affix_and_export LoadTextLines         => [ Pointer [Void], Pointer [Void] ], Pointer [ Pointer [Char] ];
        _affix_and_export UnloadTextLines       => [ Pointer [Void], Int ], Void;
        _affix_and_export TextCopy              => [ Pointer [Void], Pointer [Void] ], Int;
        _affix_and_export TextIsEqual           => [ Pointer [Void], Pointer [Void] ], Bool;
        _affix_and_export TextLength            => [ Pointer [Void] ], UInt;

        # SKIPPED (varargs/va_list): const char *TextFormat(const char *text, ...)
        _affix_and_export TextSubtext             => [ Pointer [Void], Int, Int ], String;
        _affix_and_export TextRemoveSpaces        => [ Pointer [Void] ], String;
        _affix_and_export GetTextBetween          => [ Pointer [Void], Pointer [Void], Pointer [Void] ], String;
        _affix_and_export TextReplace             => [ Pointer [Void], Pointer [Void], Pointer [Void] ], String;
        _affix_and_export TextReplaceAlloc        => [ Pointer [Void], Pointer [Void], Pointer [Void] ], String;
        _affix_and_export TextReplaceBetween      => [ Pointer [Void], Pointer [Void], Pointer [Void], Pointer [Void] ], String;
        _affix_and_export TextReplaceBetweenAlloc => [ Pointer [Void], Pointer [Void], Pointer [Void], Pointer [Void] ], String;
        _affix_and_export TextInsert              => [ Pointer [Void], Pointer [Void], Int ], String;
        _affix_and_export TextInsertAlloc         => [ Pointer [Void], Pointer [Void], Int ], String;
        _affix_and_export TextJoin                => [ Pointer [Void], Int, Pointer [Void] ],  String;
        _affix_and_export TextSplit               => [ Pointer [Void], Char, Pointer [Void] ], Pointer [ Pointer [Char] ];
        _affix_and_export TextAppend              => [ Pointer [Void], Pointer [Void], Pointer [Void] ], Void;
        _affix_and_export TextFindIndex           => [ Pointer [Void], Pointer [Void] ], Int;
        _affix_and_export TextToUpper             => [ Pointer [Void] ], String;
        _affix_and_export TextToLower             => [ Pointer [Void] ], String;
        _affix_and_export TextToPascal            => [ Pointer [Void] ], String;
        _affix_and_export TextToSnake             => [ Pointer [Void] ], String;
        _affix_and_export TextToCamel             => [ Pointer [Void] ], String;
        _affix_and_export TextToInteger           => [ Pointer [Void] ], Int;
        _affix_and_export TextToFloat             => [ Pointer [Void] ], Float;
    }

=head2 C<:models>

Module: rmodels - Basic 3d shapes/models loading and drawing functions.

=over

=item C<DrawLine3D($startPos, $endPos, $color)>

Draw a line in 3D world space

=item C<DrawPoint3D($position, $color)>

Draw a point in 3D space, actually a small line

=item C<DrawCircle3D($center, $radius, $rotationAxis, $rotationAngle, $color)>

Draw a circle in 3D world space

=item C<DrawTriangle3D($v1, $v2, $v3, $color)>

Draw a color-filled triangle (vertex in counter-clockwise order!)

=item C<DrawTriangleStrip3D($points, $pointCount, $color)>

Draw a triangle strip defined by points

=item C<DrawCube($position, $width, $height, $length, $color)>

Draw cube

=item C<DrawCubeV($position, $size, $color)>

Draw cube (Vector version)

=item C<DrawCubeWires($position, $width, $height, $length, $color)>

Draw cube wires

=item C<DrawCubeWiresV($position, $size, $color)>

Draw cube wires (Vector version)

=item C<DrawSphere($centerPos, $radius, $color)>

Draw sphere

=item C<DrawSphereEx($centerPos, $radius, $rings, $slices, $color)>

Draw sphere with extended parameters

=item C<DrawSphereWires($centerPos, $radius, $rings, $slices, $color)>

Draw sphere wires

=item C<DrawCylinder($position, $radiusTop, $radiusBottom, $height, $slices, $color)>

Draw a cylinder/cone

=item C<DrawCylinderEx($startPos, $endPos, $startRadius, $endRadius, $sides, $color)>

Draw a cylinder with base at startPos and top at endPos

=item C<DrawCylinderWires($position, $radiusTop, $radiusBottom, $height, $slices, $color)>

Draw a cylinder/cone wires

=item C<DrawCylinderWiresEx($startPos, $endPos, $startRadius, $endRadius, $sides, $color)>

Draw a cylinder wires with base at startPos and top at endPos

=item C<DrawCapsule($startPos, $endPos, $radius, $slices, $rings, $color)>

Draw a capsule with the center of its sphere caps at startPos and endPos

=item C<DrawCapsuleWires($startPos, $endPos, $radius, $slices, $rings, $color)>

Draw capsule wireframe with the center of its sphere caps at startPos and endPos

=item C<DrawPlane($centerPos, $size, $color)>

Draw a plane XZ

=item C<DrawRay($ray, $color)>

Draw a ray line

=item C<DrawGrid($slices, $spacing)>

Draw a grid (centered at (0, 0, 0))

=item C<LoadModel($fileName)>

Load model from files (meshes and materials)

=item C<LoadModelFromMesh($mesh)>

Load model from generated mesh (default material)

=item C<IsModelValid($model)>

Check if a model is valid (loaded in GPU, VAO/VBOs)

=item C<UnloadModel($model)>

Unload model (including meshes) from memory (RAM and/or VRAM)

=item C<GetModelBoundingBox($model)>

Compute model bounding box limits (considers all meshes)

=item C<DrawModel($model, $position, $scale, $tint)>

Draw a model (with texture if set)

=item C<DrawModelEx($model, $position, $rotationAxis, $rotationAngle, $scale, $tint)>

Draw a model with extended parameters

=item C<DrawModelWires($model, $position, $scale, $tint)>

Draw a model wires (with texture if set)

=item C<DrawModelWiresEx($model, $position, $rotationAxis, $rotationAngle, $scale, $tint)>

Draw a model wires (with texture if set) with extended parameters

=item C<DrawBoundingBox($box, $color)>

Draw bounding box (wires)

=item C<DrawBillboard($camera, $texture, $position, $scale, $tint)>

Draw a billboard texture

=item C<DrawBillboardRec($camera, $texture, $source, $position, $size, $tint)>

Draw a billboard texture defined by source

=item C<DrawBillboardPro($camera, $texture, $source, $position, $up, $size, $origin, $rotation, $tint)>

Draw a billboard texture defined by source and rotation

=item C<UploadMesh($mesh, $dynamic)>

Upload mesh vertex data in GPU and provide VAO/VBO ids

=item C<UpdateMeshBuffer($mesh, $index, $data, $dataSize, $offset)>

Update mesh vertex data in GPU for a specific buffer index

=item C<UnloadMesh($mesh)>

Unload mesh data from CPU and GPU

=item C<DrawMesh($mesh, $material, $transform)>

Draw a 3d mesh with material and transform

=item C<DrawMeshInstanced($mesh, $material, $transforms, $instances)>

Draw multiple mesh instances with material and different transforms

=item C<GetMeshBoundingBox($mesh)>

Compute mesh bounding box limits

=item C<GenMeshTangents($mesh)>

Compute mesh tangents

=item C<ExportMesh($mesh, $fileName)>

Export mesh data to file, returns true on success

=item C<ExportMeshAsCode($mesh, $fileName)>

Export mesh as code file (.h) defining multiple arrays of vertex attributes

=item C<GenMeshPoly($sides, $radius)>

Generate polygonal mesh

=item C<GenMeshPlane($width, $length, $resX, $resZ)>

Generate plane mesh (with subdivisions)

=item C<GenMeshCube($width, $height, $length)>

Generate cuboid mesh

=item C<GenMeshSphere($radius, $rings, $slices)>

Generate sphere mesh (standard sphere)

=item C<GenMeshHemiSphere($radius, $rings, $slices)>

Generate half-sphere mesh (no bottom cap)

=item C<GenMeshCylinder($radius, $height, $slices)>

Generate cylinder mesh

=item C<GenMeshCone($radius, $height, $slices)>

Generate cone/pyramid mesh

=item C<GenMeshTorus($radius, $size, $radSeg, $sides)>

Generate torus mesh

=item C<GenMeshKnot($radius, $size, $radSeg, $sides)>

Generate trefoil knot mesh

=item C<GenMeshHeightmap($heightmap, $size)>

Generate heightmap mesh from image data

=item C<GenMeshCubicmap($cubicmap, $cubeSize)>

Generate cubes-based map mesh from image data

=item C<LoadMaterials($fileName, $materialCount)>

Load materials from model file

=item C<LoadMaterialDefault()>

Load default material (Supports: DIFFUSE, SPECULAR, NORMAL maps)

=item C<IsMaterialValid($material)>

Check if a material is valid (shader assigned, map textures loaded in GPU)

=item C<UnloadMaterial($material)>

Unload material from GPU memory (VRAM)

=item C<SetMaterialTexture($material, $mapType, $texture)>

Set texture for a material map type (MATERIAL_MAP_DIFFUSE, MATERIAL_MAP_SPECULAR...)

=item C<SetModelMeshMaterial($model, $meshId, $materialId)>

Set material for a mesh

=item C<LoadModelAnimations($fileName, $animCount)>

Load model animations from file

=item C<UpdateModelAnimation($model, $anim, $frame)>

Update model animation pose (vertex buffers and bone matrices)

=item C<UpdateModelAnimationEx($model, $animA, $frameA, $animB, $frameB, $blend)>

Update model animation pose, blending two animations

=item C<UnloadModelAnimations($animations, $animCount)>

Unload animation array data

=item C<IsModelAnimationValid($model, $anim)>

Check model animation skeleton match

=item C<CheckCollisionSpheres($center1, $radius1, $center2, $radius2)>

Check collision between two spheres

=item C<CheckCollisionBoxes($box1, $box2)>

Check collision between two bounding boxes

=item C<CheckCollisionBoxSphere($box, $center, $radius)>

Check collision between box and sphere

=item C<GetRayCollisionSphere($ray, $center, $radius)>

Get collision info between ray and sphere

=item C<GetRayCollisionBox($ray, $box)>

Get collision info between ray and box

=item C<GetRayCollisionMesh($ray, $mesh, $transform)>

Get collision info between ray and mesh

=item C<GetRayCollisionTriangle($ray, $p1, $p2, $p3)>

Get collision info between ray and triangle

=item C<GetRayCollisionQuad($ray, $p1, $p2, $p3, $p4)>

Get collision info between ray and quad

=back

=cut

    sub _models() {
        state $done++ && return;
        _affix_and_export DrawLine3D          => [ Vector3(), Vector3(), Color() ], Void;
        _affix_and_export DrawPoint3D         => [ Vector3(), Color() ], Void;
        _affix_and_export DrawCircle3D        => [ Vector3(), Float, Vector3(), Float, Color() ], Void;
        _affix_and_export DrawTriangle3D      => [ Vector3(), Vector3(), Vector3(), Color() ], Void;
        _affix_and_export DrawTriangleStrip3D => [ Pointer [Void], Int, Color() ], Void;
        _affix_and_export DrawCube            => [ Vector3(), Float, Float, Float, Color() ], Void;
        _affix_and_export DrawCubeV           => [ Vector3(), Vector3(), Color() ], Void;
        _affix_and_export DrawCubeWires       => [ Vector3(), Float, Float, Float, Color() ], Void;
        _affix_and_export DrawCubeWiresV      => [ Vector3(), Vector3(), Color() ], Void;
        _affix_and_export DrawSphere          => [ Vector3(), Float, Color() ], Void;
        _affix_and_export DrawSphereEx        => [ Vector3(), Float, Int, Int, Color() ], Void;
        _affix_and_export DrawSphereWires     => [ Vector3(), Float, Int, Int, Color() ], Void;
        _affix_and_export DrawCylinder        => [ Vector3(), Float, Float, Float, Int, Color() ], Void;
        _affix_and_export DrawCylinderEx      => [ Vector3(), Vector3(), Float, Float, Int, Color() ], Void;
        _affix_and_export DrawCylinderWires   => [ Vector3(), Float, Float, Float, Int, Color() ], Void;
        _affix_and_export DrawCylinderWiresEx => [ Vector3(), Vector3(), Float, Float, Int, Color() ], Void;
        _affix_and_export DrawCapsule         => [ Vector3(), Vector3(), Float, Int,   Int, Color() ], Void;
        _affix_and_export DrawCapsuleWires    => [ Vector3(), Vector3(), Float, Int,   Int, Color() ], Void;
        _affix_and_export DrawPlane           => [ Vector3(), Vector2(), Color() ], Void;
        _affix_and_export DrawRay             => [ Ray(), Color() ], Void;
        _affix_and_export DrawGrid            => [ Int, Float ], Void;
        _affix_and_export LoadModel           => [ Pointer [Void] ], Model();
        _affix_and_export LoadModelFromMesh   => [ Mesh() ],  Model();
        _affix_and_export IsModelValid        => [ Model() ], Bool;
        _affix_and_export UnloadModel         => [ Model() ], Void;
        _affix_and_export GetModelBoundingBox => [ Model() ], BoundingBox();
        _affix_and_export DrawModel           => [ Model(), Vector3(), Float, Color() ], Void;
        _affix_and_export DrawModelEx         => [ Model(), Vector3(), Vector3(), Float, Vector3(), Color() ], Void;
        _affix_and_export DrawModelWires      => [ Model(), Vector3(), Float, Color() ], Void;
        _affix_and_export DrawModelWiresEx    => [ Model(), Vector3(), Vector3(), Float, Vector3(), Color() ], Void;
        _affix_and_export DrawBoundingBox     => [ BoundingBox(), Color() ], Void;
        _affix_and_export DrawBillboard       => [ Camera(), Texture2D(), Vector3(), Float, Color() ], Void;
        _affix_and_export DrawBillboardRec    => [ Camera(), Texture2D(), Rectangle(), Vector3(), Vector2(), Color() ], Void;
        _affix_and_export
            DrawBillboardPro => [ Camera(), Texture2D(), Rectangle(), Vector3(), Vector3(), Vector2(), Vector2(), Float, Color() ],
            Void;
        _affix_and_export UploadMesh              => [ Pointer [Void], Bool ], Void;
        _affix_and_export UpdateMeshBuffer        => [ Mesh(), Int, Pointer [Void], Int, Int ], Void;
        _affix_and_export UnloadMesh              => [ Mesh() ], Void;
        _affix_and_export DrawMesh                => [ Mesh(), Material(), Matrix() ], Void;
        _affix_and_export DrawMeshInstanced       => [ Mesh(), Material(), Pointer [Void], Int ], Void;
        _affix_and_export GetMeshBoundingBox      => [ Mesh() ], BoundingBox();
        _affix_and_export GenMeshTangents         => [ Pointer [Void] ], Void;
        _affix_and_export ExportMesh              => [ Mesh(), Pointer [Void] ], Bool;
        _affix_and_export ExportMeshAsCode        => [ Mesh(), Pointer [Void] ], Bool;
        _affix_and_export GenMeshPoly             => [ Int, Float ], Mesh();
        _affix_and_export GenMeshPlane            => [ Float, Float, Int, Int ], Mesh();
        _affix_and_export GenMeshCube             => [ Float, Float, Float ], Mesh();
        _affix_and_export GenMeshSphere           => [ Float, Int, Int ],     Mesh();
        _affix_and_export GenMeshHemiSphere       => [ Float, Int, Int ],     Mesh();
        _affix_and_export GenMeshCylinder         => [ Float, Float, Int ],   Mesh();
        _affix_and_export GenMeshCone             => [ Float, Float, Int ],   Mesh();
        _affix_and_export GenMeshTorus            => [ Float, Float, Int, Int ], Mesh();
        _affix_and_export GenMeshKnot             => [ Float, Float, Int, Int ], Mesh();
        _affix_and_export GenMeshHeightmap        => [ Image(), Vector3() ], Mesh();
        _affix_and_export GenMeshCubicmap         => [ Image(), Vector3() ], Mesh();
        _affix_and_export LoadMaterials           => [ Pointer [Void], Pointer [Void] ], Pointer [ Material() ];
        _affix_and_export LoadMaterialDefault     => [], Material();
        _affix_and_export IsMaterialValid         => [ Material() ], Bool;
        _affix_and_export UnloadMaterial          => [ Material() ], Void;
        _affix_and_export SetMaterialTexture      => [ Pointer [Void], Int, Texture2D() ], Void;
        _affix_and_export SetModelMeshMaterial    => [ Pointer [Void], Int, Int ], Void;
        _affix_and_export LoadModelAnimations     => [ Pointer [Void], Pointer [Void] ], Pointer [ ModelAnimation() ];
        _affix_and_export UpdateModelAnimation    => [ Model(), ModelAnimation(), Float ], Void;
        _affix_and_export UpdateModelAnimationEx  => [ Model(), ModelAnimation(), Float, ModelAnimation(), Float, Float ], Void;
        _affix_and_export UnloadModelAnimations   => [ Pointer [Void], Int ], Void;
        _affix_and_export IsModelAnimationValid   => [ Model(), ModelAnimation() ], Bool;
        _affix_and_export CheckCollisionSpheres   => [ Vector3(), Float, Vector3(), Float ], Bool;
        _affix_and_export CheckCollisionBoxes     => [ BoundingBox(), BoundingBox() ], Bool;
        _affix_and_export CheckCollisionBoxSphere => [ BoundingBox(), Vector3(), Float ], Bool;
        _affix_and_export GetRayCollisionSphere   => [ Ray(), Vector3(), Float ],         RayCollision();
        _affix_and_export GetRayCollisionBox      => [ Ray(), BoundingBox() ], RayCollision();
        _affix_and_export GetRayCollisionMesh     => [ Ray(), Mesh(), Matrix() ], RayCollision();
        _affix_and_export GetRayCollisionTriangle => [ Ray(), Vector3(), Vector3(), Vector3() ], RayCollision();
        _affix_and_export GetRayCollisionQuad     => [ Ray(), Vector3(), Vector3(), Vector3(), Vector3() ], RayCollision();
    }

=head2 C<:audio>

Module: raudio - Audio loading and playing functions.

=over

=item C<InitAudioDevice()>

Initialize audio device and context

=item C<CloseAudioDevice()>

Close the audio device and context

=item C<IsAudioDeviceReady()>

Check if audio device has been initialized successfully

=item C<SetMasterVolume($volume)>

Set master volume (listener)

=item C<GetMasterVolume()>

Get master volume (listener)

=item C<LoadWave($fileName)>

Load wave data from file

=item C<LoadWaveFromMemory($fileType, $fileData, $dataSize)>

Load wave from memory buffer, fileType refers to extension: i.e. '.wav'

=item C<IsWaveValid($wave)>

Checks if wave data is valid (data loaded and parameters)

=item C<LoadSound($fileName)>

Load sound from file

=item C<LoadSoundFromWave($wave)>

Load sound from wave data

=item C<LoadSoundAlias($source)>

Create a new sound that shares the same sample data as the source sound, does not own the sound data

=item C<IsSoundValid($sound)>

Checks if a sound is valid (data loaded and buffers initialized)

=item C<UpdateSound($sound, $data, $sampleCount)>

Update sound buffer with new data (default data format: 32 bit float, stereo)

=item C<UnloadWave($wave)>

Unload wave data

=item C<UnloadSound($sound)>

Unload sound

=item C<UnloadSoundAlias($alias)>

Unload a sound alias (does not deallocate sample data)

=item C<ExportWave($wave, $fileName)>

Export wave data to file, returns true on success

=item C<ExportWaveAsCode($wave, $fileName)>

Export wave sample data to code (.h), returns true on success

=item C<PlaySound($sound)>

Play a sound

=item C<StopSound($sound)>

Stop playing a sound

=item C<PauseSound($sound)>

Pause a sound

=item C<ResumeSound($sound)>

Resume a paused sound

=item C<IsSoundPlaying($sound)>

Check if a sound is currently playing

=item C<SetSoundVolume($sound, $volume)>

Set volume for a sound (1.0 is max level)

=item C<SetSoundPitch($sound, $pitch)>

Set pitch for a sound (1.0 is base level)

=item C<SetSoundPan($sound, $pan)>

Set pan for a sound (-1.0 left, 0.0 center, 1.0 right)

=item C<WaveCopy($wave)>

Copy a wave to a new wave

=item C<WaveCrop($wave, $initFrame, $finalFrame)>

Crop a wave to defined frames range

=item C<WaveFormat($wave, $sampleRate, $sampleSize, $channels)>

Convert wave data to desired format

=item C<LoadWaveSamples($wave)>

Load samples data from wave as a 32bit float data array

=item C<UnloadWaveSamples($samples)>

Unload samples data loaded with LoadWaveSamples()

=item C<LoadMusicStream($fileName)>

Load music stream from file

=item C<LoadMusicStreamFromMemory($fileType, $data, $dataSize)>

Load music stream from data

=item C<IsMusicValid($music)>

Checks if a music stream is valid (context and buffers initialized)

=item C<UnloadMusicStream($music)>

Unload music stream

=item C<PlayMusicStream($music)>

Start music playing

=item C<IsMusicStreamPlaying($music)>

Check if music is playing

=item C<UpdateMusicStream($music)>

Updates buffers for music streaming

=item C<StopMusicStream($music)>

Stop music playing

=item C<PauseMusicStream($music)>

Pause music playing

=item C<ResumeMusicStream($music)>

Resume playing paused music

=item C<SeekMusicStream($music, $position)>

Seek music to a position (in seconds)

=item C<SetMusicVolume($music, $volume)>

Set volume for music (1.0 is max level)

=item C<SetMusicPitch($music, $pitch)>

Set pitch for a music (1.0 is base level)

=item C<SetMusicPan($music, $pan)>

Set pan for a music (-1.0 left, 0.0 center, 1.0 right)

=item C<GetMusicTimeLength($music)>

Get music time length (in seconds)

=item C<GetMusicTimePlayed($music)>

Get current music time played (in seconds)

=item C<LoadAudioStream($sampleRate, $sampleSize, $channels)>

Load audio stream (to stream raw audio pcm data)

=item C<IsAudioStreamValid($stream)>

Checks if an audio stream is valid (buffers initialized)

=item C<UnloadAudioStream($stream)>

Unload audio stream and free memory

=item C<UpdateAudioStream($stream, $data, $frameCount)>

Update audio stream buffers with data

=item C<IsAudioStreamProcessed($stream)>

Check if any audio stream buffers requires refill

=item C<PlayAudioStream($stream)>

Play audio stream

=item C<PauseAudioStream($stream)>

Pause audio stream

=item C<ResumeAudioStream($stream)>

Resume audio stream

=item C<IsAudioStreamPlaying($stream)>

Check if audio stream is playing

=item C<StopAudioStream($stream)>

Stop audio stream

=item C<SetAudioStreamVolume($stream, $volume)>

Set volume for audio stream (1.0 is max level)

=item C<SetAudioStreamPitch($stream, $pitch)>

Set pitch for audio stream (1.0 is base level)

=item C<SetAudioStreamPan($stream, $pan)>

Set pan for audio stream (-1.0 to 1.0 range, 0.0 is centered)

=item C<SetAudioStreamBufferSizeDefault($size)>

Default size for new audio streams

=item C<SetAudioStreamCallback($stream, $callback)>

Audio thread callback to request new data

=item C<AttachAudioStreamProcessor($stream, $processor)>

Attach audio stream processor to stream, receives frames x 2 samples as 'float' (stereo)

=item C<DetachAudioStreamProcessor($stream, $processor)>

Detach audio stream processor from stream

=item C<AttachAudioMixedProcessor($processor)>

Attach audio stream processor to the entire audio pipeline, receives frames x 2 samples as 'float' (stereo)

=item C<DetachAudioMixedProcessor($processor)>

Detach audio stream processor from the entire audio pipeline

=back

=cut

    sub _audio() {
        state $done++ && return;
        _affix_and_export InitAudioDevice                 => [], Void;
        _affix_and_export CloseAudioDevice                => [], Void;
        _affix_and_export IsAudioDeviceReady              => [], Bool;
        _affix_and_export SetMasterVolume                 => [Float], Void;
        _affix_and_export GetMasterVolume                 => [], Float;
        _affix_and_export LoadWave                        => [ Pointer [Void] ], Wave();
        _affix_and_export LoadWaveFromMemory              => [ Pointer [Void], Pointer [Void], Int ], Wave();
        _affix_and_export IsWaveValid                     => [ Wave() ], Bool;
        _affix_and_export LoadSound                       => [ Pointer [Void] ], Sound();
        _affix_and_export LoadSoundFromWave               => [ Wave() ],  Sound();
        _affix_and_export LoadSoundAlias                  => [ Sound() ], Sound();
        _affix_and_export IsSoundValid                    => [ Sound() ], Bool;
        _affix_and_export UpdateSound                     => [ Sound(), Pointer [Void], Int ], Void;
        _affix_and_export UnloadWave                      => [ Wave() ],  Void;
        _affix_and_export UnloadSound                     => [ Sound() ], Void;
        _affix_and_export UnloadSoundAlias                => [ Sound() ], Void;
        _affix_and_export ExportWave                      => [ Wave(), Pointer [Void] ], Bool;
        _affix_and_export ExportWaveAsCode                => [ Wave(), Pointer [Void] ], Bool;
        _affix_and_export PlaySound                       => [ Sound() ], Void;
        _affix_and_export StopSound                       => [ Sound() ], Void;
        _affix_and_export PauseSound                      => [ Sound() ], Void;
        _affix_and_export ResumeSound                     => [ Sound() ], Void;
        _affix_and_export IsSoundPlaying                  => [ Sound() ], Bool;
        _affix_and_export SetSoundVolume                  => [ Sound(), Float ], Void;
        _affix_and_export SetSoundPitch                   => [ Sound(), Float ], Void;
        _affix_and_export SetSoundPan                     => [ Sound(), Float ], Void;
        _affix_and_export WaveCopy                        => [ Wave() ], Wave();
        _affix_and_export WaveCrop                        => [ Pointer [Void], Int, Int ], Void;
        _affix_and_export WaveFormat                      => [ Pointer [Void], Int, Int, Int ], Void;
        _affix_and_export LoadWaveSamples                 => [ Wave() ], Pointer [Float];
        _affix_and_export UnloadWaveSamples               => [ Pointer [Void] ], Void;
        _affix_and_export LoadMusicStream                 => [ Pointer [Void] ], Music();
        _affix_and_export LoadMusicStreamFromMemory       => [ Pointer [Void], Pointer [Void], Int ], Music();
        _affix_and_export IsMusicValid                    => [ Music() ], Bool;
        _affix_and_export UnloadMusicStream               => [ Music() ], Void;
        _affix_and_export PlayMusicStream                 => [ Music() ], Void;
        _affix_and_export IsMusicStreamPlaying            => [ Music() ], Bool;
        _affix_and_export UpdateMusicStream               => [ Music() ], Void;
        _affix_and_export StopMusicStream                 => [ Music() ], Void;
        _affix_and_export PauseMusicStream                => [ Music() ], Void;
        _affix_and_export ResumeMusicStream               => [ Music() ], Void;
        _affix_and_export SeekMusicStream                 => [ Music(), Float ], Void;
        _affix_and_export SetMusicVolume                  => [ Music(), Float ], Void;
        _affix_and_export SetMusicPitch                   => [ Music(), Float ], Void;
        _affix_and_export SetMusicPan                     => [ Music(), Float ], Void;
        _affix_and_export GetMusicTimeLength              => [ Music() ], Float;
        _affix_and_export GetMusicTimePlayed              => [ Music() ], Float;
        _affix_and_export LoadAudioStream                 => [ UInt, UInt, UInt ], AudioStream();
        _affix_and_export IsAudioStreamValid              => [ AudioStream() ], Bool;
        _affix_and_export UnloadAudioStream               => [ AudioStream() ], Void;
        _affix_and_export UpdateAudioStream               => [ AudioStream(), Pointer [Void], Int ], Void;
        _affix_and_export IsAudioStreamProcessed          => [ AudioStream() ], Bool;
        _affix_and_export PlayAudioStream                 => [ AudioStream() ], Void;
        _affix_and_export PauseAudioStream                => [ AudioStream() ], Void;
        _affix_and_export ResumeAudioStream               => [ AudioStream() ], Void;
        _affix_and_export IsAudioStreamPlaying            => [ AudioStream() ], Bool;
        _affix_and_export StopAudioStream                 => [ AudioStream() ], Void;
        _affix_and_export SetAudioStreamVolume            => [ AudioStream(), Float ], Void;
        _affix_and_export SetAudioStreamPitch             => [ AudioStream(), Float ], Void;
        _affix_and_export SetAudioStreamPan               => [ AudioStream(), Float ], Void;
        _affix_and_export SetAudioStreamBufferSizeDefault => [Int], Void;
        _affix_and_export SetAudioStreamCallback          => [ AudioStream(), AudioCallback() ], Void;
        _affix_and_export AttachAudioStreamProcessor      => [ AudioStream(), AudioCallback() ], Void;
        _affix_and_export DetachAudioStreamProcessor      => [ AudioStream(), AudioCallback() ], Void;
        _affix_and_export AttachAudioMixedProcessor       => [ AudioCallback() ], Void;
        _affix_and_export DetachAudioMixedProcessor       => [ AudioCallback() ], Void;
    }

=head2 C<:math>

Complete raymath 6.0 bindings. Vectors, matrices and quaternions are Perl hash references; constants C<PI>, C<EPSILON>,
C<DEG2RAD> and C<RAD2DEG> are exported. Functions with pointer outputs (C<Vector3OrthoNormalize>,
C<QuaternionToAxisAngle>, C<MatrixDecompose>) use ergonomic Perl wrappers.

=over

=item C<PI>, C<EPSILON>, C<DEG2RAD>, C<RAD2DEG>

Common raymath constants.

=item C<Vector3ToFloat($v)>, C<MatrixToFloat($m)>

Perl equivalents of the C macros, returning plain array references.

=item C<Clamp($value, $min, $max)>

Clamp float value

=item C<Lerp($start, $end, $amount)>

Calculate linear interpolation between two floats

=item C<Normalize($value, $start, $end)>

Normalize input value within input range

=item C<Remap($value, $inputStart, $inputEnd, $outputStart, $outputEnd)>

Remap input value within input range to output range

=item C<Wrap($value, $min, $max)>

Wrap input value from min to max

=item C<FloatEquals($x, $y)>

Check whether two given floats are almost equal

=item C<Vector2Zero()>

Vector with components value 0.0f

=item C<Vector2One()>

Vector with components value 1.0f

=item C<Vector2Add($v1, $v2)>

Add two vectors (v1 + v2)

=item C<Vector2AddValue($v, $add)>

Add vector and float value

=item C<Vector2Subtract($v1, $v2)>

Subtract two vectors (v1 - v2)

=item C<Vector2SubtractValue($v, $sub)>

Subtract vector by float value

=item C<Vector2Length($v)>

Calculate vector length

=item C<Vector2LengthSqr($v)>

Calculate vector square length

=item C<Vector2DotProduct($v1, $v2)>

Calculate two vectors dot product

=item C<Vector2CrossProduct($v1, $v2)>

Calculate two vectors cross product

=item C<Vector2Distance($v1, $v2)>

Calculate distance between two vectors

=item C<Vector2DistanceSqr($v1, $v2)>

Calculate square distance between two vectors

=item C<Vector2Angle($v1, $v2)>

Calculate the signed angle from v1 to v2, relative to the origin (0, 0) NOTE: Coordinate system convention: positive X
right, positive Y down positive angles appear clockwise, and negative angles appear counterclockwise

=item C<Vector2LineAngle($start, $end)>

Calculate angle defined by a two vectors line NOTE: Parameters need to be normalized Current implementation should be
aligned with glm::angle

=item C<Vector2Scale($v, $scale)>

Scale vector (multiply by value)

=item C<Vector2Multiply($v1, $v2)>

Multiply vector by vector

=item C<Vector2Negate($v)>

Negate vector

=item C<Vector2Divide($v1, $v2)>

Divide vector by vector

=item C<Vector2Normalize($v)>

Normalize provided vector

=item C<Vector2Transform($v, $mat)>

Transforms a Vector2 by a given Matrix

=item C<Vector2Lerp($v1, $v2, $amount)>

Calculate linear interpolation between two vectors

=item C<Vector2Reflect($v, $normal)>

Calculate reflected vector to normal

=item C<Vector2Min($v1, $v2)>

Get min value for each pair of components

=item C<Vector2Max($v1, $v2)>

Get max value for each pair of components

=item C<Vector2Rotate($v, $angle)>

Rotate vector by angle

=item C<Vector2MoveTowards($v, $target, $maxDistance)>

Move Vector towards target

=item C<Vector2Invert($v)>

Invert the given vector

=item C<Vector2Clamp($v, $min, $max)>

Clamp the components of the vector between min and max values specified by the given vectors

=item C<Vector2ClampValue($v, $min, $max)>

Clamp the magnitude of the vector between two min and max values

=item C<Vector2Equals($p, $q)>

Check whether two given vectors are almost equal

=item C<Vector2Refract($v, $n, $r)>

Compute the direction of a refracted ray v: normalized direction of the incoming ray n: normalized normal vector of the
interface of two optical media r: ratio of the refractive index of the medium from where the ray comes to the
refractive index of the medium on the other side of the surface

=item C<Vector3Zero()>

Vector with components value 0.0f

=item C<Vector3One()>

Vector with components value 1.0f

=item C<Vector3Add($v1, $v2)>

Add two vectors

=item C<Vector3AddValue($v, $add)>

Add vector and float value

=item C<Vector3Subtract($v1, $v2)>

Subtract two vectors

=item C<Vector3SubtractValue($v, $sub)>

Subtract vector by float value

=item C<Vector3Scale($v, $scalar)>

Multiply vector by scalar

=item C<Vector3Multiply($v1, $v2)>

Multiply vector by vector

=item C<Vector3CrossProduct($v1, $v2)>

Calculate two vectors cross product

=item C<Vector3Perpendicular($v)>

Calculate one vector perpendicular vector

=item C<Vector3Length($v)>

Calculate vector length

=item C<Vector3LengthSqr($v)>

Calculate vector square length

=item C<Vector3DotProduct($v1, $v2)>

Calculate two vectors dot product

=item C<Vector3Distance($v1, $v2)>

Calculate distance between two vectors

=item C<Vector3DistanceSqr($v1, $v2)>

Calculate square distance between two vectors

=item C<Vector3Angle($v1, $v2)>

Calculate angle between two vectors

=item C<Vector3Negate($v)>

Negate provided vector (invert direction)

=item C<Vector3Divide($v1, $v2)>

Divide vector by vector

=item C<Vector3Normalize($v)>

Normalize provided vector

=item C<Vector3Project($v1, $v2)>

Calculate the projection of the vector v1 on to v2

=item C<Vector3Reject($v1, $v2)>

Calculate the rejection of the vector v1 on to v2

=item C<Vector3OrthoNormalize($v1, $v2)>

Orthonormalize provided vectors Makes vectors normalized and orthogonal to each other Gram-Schmidt function
implementation

=item C<Vector3Transform($v, $mat)>

Transforms a Vector3 by a given Matrix

=item C<Vector3RotateByQuaternion($v, $q)>

Transform a vector by quaternion rotation

=item C<Vector3RotateByAxisAngle($v, $axis, $angle)>

Rotates a vector around an axis

=item C<Vector3MoveTowards($v, $target, $maxDistance)>

Move Vector towards target

=item C<Vector3Lerp($v1, $v2, $amount)>

Calculate linear interpolation between two vectors

=item C<Vector3CubicHermite($v1, $tangent1, $v2, $tangent2, $amount)>

Calculate cubic hermite interpolation between two vectors and their tangents as described in the GLTF 2.0
specification: https://registry.khronos.org/glTF/specs/2.0/glTF-2.0.html#interpolation-cubic

=item C<Vector3Reflect($v, $normal)>

Calculate reflected vector to normal

=item C<Vector3Min($v1, $v2)>

Get min value for each pair of components

=item C<Vector3Max($v1, $v2)>

Get max value for each pair of components

=item C<Vector3Barycenter($p, $a, $b, $c)>

Compute barycenter coordinates (u, v, w) for point p with respect to triangle (a, b, c) NOTE: Assumes P is on the plane
of the triangle

=item C<Vector3Unproject($source, $projection, $view)>

Projects a Vector3 from screen space into object space NOTE: Self-contained function, no other raymath functions are
called

=item C<Vector3ToFloatV($v)>

Get Vector3 as float array

=item C<Vector3Invert($v)>

Invert the given vector

=item C<Vector3Clamp($v, $min, $max)>

Clamp the components of the vector between min and max values specified by the given vectors

=item C<Vector3ClampValue($v, $min, $max)>

Clamp the magnitude of the vector between two values

=item C<Vector3Equals($p, $q)>

Check whether two given vectors are almost equal

=item C<Vector3Refract($v, $n, $r)>

Compute the direction of a refracted ray v: normalized direction of the incoming ray n: normalized normal vector of the
interface of two optical media r: ratio of the refractive index of the medium from where the ray comes to the
refractive index of the medium on the other side of the surface

=item C<Vector4Zero()>

---------------------------------------------------------------------------------- Module Functions Definition -
Vector4 math ---------------------------------------------------------------------------------- Get vector zero

=item C<Vector4One()>

Get vector one

=item C<Vector4Add($v1, $v2)>

Add two vectors

=item C<Vector4AddValue($v, $add)>

Add value to vector components

=item C<Vector4Subtract($v1, $v2)>

Substract vectors

=item C<Vector4SubtractValue($v, $add)>

Substract value from vector components

=item C<Vector4Length($v)>

Vector length

=item C<Vector4LengthSqr($v)>

Vector square length

=item C<Vector4DotProduct($v1, $v2)>

Vectors dot product

=item C<Vector4Distance($v1, $v2)>

Calculate distance between two vectors

=item C<Vector4DistanceSqr($v1, $v2)>

Calculate square distance between two vectors

=item C<Vector4Scale($v, $scale)>

Scale vector components by value (multiply)

=item C<Vector4Multiply($v1, $v2)>

Multiply vector by vector

=item C<Vector4Negate($v)>

Negate vector

=item C<Vector4Divide($v1, $v2)>

Divide vector by vector

=item C<Vector4Normalize($v)>

Normalize provided vector

=item C<Vector4Min($v1, $v2)>

Get min value for each pair of components

=item C<Vector4Max($v1, $v2)>

Get max value for each pair of components

=item C<Vector4Lerp($v1, $v2, $amount)>

Calculate linear interpolation between two vectors

=item C<Vector4MoveTowards($v, $target, $maxDistance)>

Move Vector towards target

=item C<Vector4Invert($v)>

Invert the given vector

=item C<Vector4Equals($p, $q)>

Check whether two given vectors are almost equal

=item C<MatrixDeterminant($mat)>

Compute matrix determinant

=item C<MatrixTrace($mat)>

Get the trace of the matrix (sum of the values along the diagonal)

=item C<MatrixTranspose($mat)>

Transposes provided matrix

=item C<MatrixInvert($mat)>

Invert provided matrix

=item C<MatrixIdentity()>

Get identity matrix

=item C<MatrixAdd($left, $right)>

Add two matrices

=item C<MatrixSubtract($left, $right)>

Subtract two matrices (left - right)

=item C<MatrixMultiply($left, $right)>

Get two matrix multiplication NOTE: When multiplying matrices... the order matters!

=item C<MatrixMultiplyValue($left, $value)>

Multiply matrix components by value

=item C<MatrixTranslate($x, $y, $z)>

Get translation matrix

=item C<MatrixRotate($axis, $angle)>

Create rotation matrix from axis and angle NOTE: Angle should be provided in radians

=item C<MatrixRotateX($angle)>

Get x-rotation matrix NOTE: Angle must be provided in radians

=item C<MatrixRotateY($angle)>

Get y-rotation matrix NOTE: Angle must be provided in radians

=item C<MatrixRotateZ($angle)>

Get z-rotation matrix NOTE: Angle must be provided in radians

=item C<MatrixRotateXYZ($angle)>

Get xyz-rotation matrix NOTE: Angle must be provided in radians

=item C<MatrixRotateZYX($angle)>

Get zyx-rotation matrix NOTE: Angle must be provided in radians

=item C<MatrixScale($x, $y, $z)>

Get scaling matrix

=item C<MatrixFrustum($left, $right, $bottom, $top, $nearPlane, $farPlane)>

Get perspective projection matrix

=item C<MatrixPerspective($fovY, $aspect, $nearPlane, $farPlane)>

Get perspective projection matrix NOTE: Fovy angle must be provided in radians

=item C<MatrixOrtho($left, $right, $bottom, $top, $nearPlane, $farPlane)>

Get orthographic projection matrix

=item C<MatrixLookAt($eye, $target, $up)>

Get camera look-at matrix (view matrix)

=item C<MatrixToFloatV($mat)>

Get float array of matrix data

=item C<QuaternionAdd($q1, $q2)>

Add two quaternions

=item C<QuaternionAddValue($q, $add)>

Add quaternion and float value

=item C<QuaternionSubtract($q1, $q2)>

Subtract two quaternions

=item C<QuaternionSubtractValue($q, $sub)>

Subtract quaternion and float value

=item C<QuaternionIdentity()>

Get identity quaternion

=item C<QuaternionLength($q)>

Computes the length of a quaternion

=item C<QuaternionNormalize($q)>

Normalize provided quaternion

=item C<QuaternionInvert($q)>

Invert provided quaternion

=item C<QuaternionMultiply($q1, $q2)>

Calculate two quaternion multiplication

=item C<QuaternionScale($q, $mul)>

Scale quaternion by float value

=item C<QuaternionDivide($q1, $q2)>

Divide two quaternions

=item C<QuaternionLerp($q1, $q2, $amount)>

Calculate linear interpolation between two quaternions

=item C<QuaternionNlerp($q1, $q2, $amount)>

Calculate slerp-optimized interpolation between two quaternions

=item C<QuaternionSlerp($q1, $q2, $amount)>

Calculates spherical linear interpolation between two quaternions

=item C<QuaternionCubicHermiteSpline($q1, $outTangent1, $q2, $inTangent2, $t)>

Calculate quaternion cubic spline interpolation using Cubic Hermite Spline algorithm as described in the GLTF 2.0
specification: https://registry.khronos.org/glTF/specs/2.0/glTF-2.0.html#interpolation-cubic

=item C<QuaternionFromVector3ToVector3($from, $to)>

Calculate quaternion based on the rotation from one vector to another

=item C<QuaternionFromMatrix($mat)>

Get a quaternion for a given rotation matrix

=item C<QuaternionToMatrix($q)>

Get a matrix for a given quaternion

=item C<QuaternionFromAxisAngle($axis, $angle)>

Get rotation quaternion for an angle and axis NOTE: Angle must be provided in radians

=item C<QuaternionToAxisAngle($q, $outAxis, $outAngle)>

Get the rotation angle and axis for a given quaternion

=item C<QuaternionFromEuler($pitch, $yaw, $roll)>

Get the quaternion equivalent to Euler angles NOTE: Rotation order is ZYX

=item C<QuaternionToEuler($q)>

Get the Euler angles equivalent to quaternion (roll, pitch, yaw) NOTE: Angles are returned in a Vector3 struct in
radians

=item C<QuaternionTransform($q, $mat)>

Transform a quaternion given a transformation matrix

=item C<QuaternionEquals($p, $q)>

Check whether two given quaternions are almost equal

=item C<MatrixCompose($translation, $rotation, $scale)>

Compose a transformation matrix from rotational, translational and scaling components TODO: This function is not
following raymath conventions defined in header: NOT self-contained

=item C<MatrixDecompose($mat, $translation, $rotation, $scale)>

Decompose a transformation matrix into its rotational, translational and scaling components and remove shear TODO: This
function is not following raymath conventions defined in header: NOT self-contained

=back

=cut

    sub _math() {
        state $done++ && return;
        use constant {
            PI      => 3.14159265358979323846,
            EPSILON => 0.000001,
            DEG2RAD => ( 3.14159265358979323846 / 180.0 ),
            RAD2DEG => ( 180.0 / 3.14159265358979323846 )
        };
        _typedef_and_export float3  => Struct [ v => Array [ Float, 3 ] ];
        _typedef_and_export float16 => Struct [ v => Array [ Float, 16 ] ];
        _func_and_export( 'Vector3ToFloat', sub { [ @{ Vector3ToFloatV( $_[0] )->{v} } ] } );
        _func_and_export( 'MatrixToFloat',  sub { [ @{ MatrixToFloatV( $_[0] )->{v} } ] } );
        push @{ $EXPORT_TAGS{math} }, qw[PI EPSILON DEG2RAD RAD2DEG];
        _try_affix_and_export 'Clamp',                          [ Float, Float, Float ],               Float;
        _try_affix_and_export 'Lerp',                           [ Float, Float, Float ],               Float;
        _try_affix_and_export 'Normalize',                      [ Float, Float, Float ],               Float;
        _try_affix_and_export 'Remap',                          [ Float, Float, Float, Float, Float ], Float;
        _try_affix_and_export 'Wrap',                           [ Float, Float, Float ],               Float;
        _try_affix_and_export 'FloatEquals',                    [ Float, Float ],                      Int;
        _try_affix_and_export 'Vector2Zero',                    [],                                    Vector2();
        _try_affix_and_export 'Vector2One',                     [],                                    Vector2();
        _try_affix_and_export 'Vector2Add',                     [ Vector2(), Vector2() ],              Vector2();
        _try_affix_and_export 'Vector2AddValue',                [ Vector2(), Float ],                  Vector2();
        _try_affix_and_export 'Vector2Subtract',                [ Vector2(), Vector2() ],              Vector2();
        _try_affix_and_export 'Vector2SubtractValue',           [ Vector2(), Float ],                  Vector2();
        _try_affix_and_export 'Vector2Length',                  [ Vector2() ],                         Float;
        _try_affix_and_export 'Vector2LengthSqr',               [ Vector2() ],                         Float;
        _try_affix_and_export 'Vector2DotProduct',              [ Vector2(), Vector2() ], Float;
        _try_affix_and_export 'Vector2CrossProduct',            [ Vector2(), Vector2() ], Float;
        _try_affix_and_export 'Vector2Distance',                [ Vector2(), Vector2() ], Float;
        _try_affix_and_export 'Vector2DistanceSqr',             [ Vector2(), Vector2() ], Float;
        _try_affix_and_export 'Vector2Angle',                   [ Vector2(), Vector2() ], Float;
        _try_affix_and_export 'Vector2LineAngle',               [ Vector2(), Vector2() ], Float;
        _try_affix_and_export 'Vector2Scale',                   [ Vector2(), Float ],     Vector2();
        _try_affix_and_export 'Vector2Multiply',                [ Vector2(), Vector2() ], Vector2();
        _try_affix_and_export 'Vector2Negate',                  [ Vector2() ],                       Vector2();
        _try_affix_and_export 'Vector2Divide',                  [ Vector2(), Vector2() ],            Vector2();
        _try_affix_and_export 'Vector2Normalize',               [ Vector2() ],                       Vector2();
        _try_affix_and_export 'Vector2Transform',               [ Vector2(), Matrix() ],             Vector2();
        _try_affix_and_export 'Vector2Lerp',                    [ Vector2(), Vector2(), Float ],     Vector2();
        _try_affix_and_export 'Vector2Reflect',                 [ Vector2(), Vector2() ],            Vector2();
        _try_affix_and_export 'Vector2Min',                     [ Vector2(), Vector2() ],            Vector2();
        _try_affix_and_export 'Vector2Max',                     [ Vector2(), Vector2() ],            Vector2();
        _try_affix_and_export 'Vector2Rotate',                  [ Vector2(), Float ],                Vector2();
        _try_affix_and_export 'Vector2MoveTowards',             [ Vector2(), Vector2(), Float ],     Vector2();
        _try_affix_and_export 'Vector2Invert',                  [ Vector2() ],                       Vector2();
        _try_affix_and_export 'Vector2Clamp',                   [ Vector2(), Vector2(), Vector2() ], Vector2();
        _try_affix_and_export 'Vector2ClampValue',              [ Vector2(), Float, Float ],         Vector2();
        _try_affix_and_export 'Vector2Equals',                  [ Vector2(), Vector2() ],            Int;
        _try_affix_and_export 'Vector2Refract',                 [ Vector2(), Vector2(), Float ],     Vector2();
        _try_affix_and_export 'Vector3Zero',                    [],                                  Vector3();
        _try_affix_and_export 'Vector3One',                     [],                                  Vector3();
        _try_affix_and_export 'Vector3Add',                     [ Vector3(), Vector3() ], Vector3();
        _try_affix_and_export 'Vector3AddValue',                [ Vector3(), Float ],     Vector3();
        _try_affix_and_export 'Vector3Subtract',                [ Vector3(), Vector3() ], Vector3();
        _try_affix_and_export 'Vector3SubtractValue',           [ Vector3(), Float ],     Vector3();
        _try_affix_and_export 'Vector3Scale',                   [ Vector3(), Float ],     Vector3();
        _try_affix_and_export 'Vector3Multiply',                [ Vector3(), Vector3() ], Vector3();
        _try_affix_and_export 'Vector3CrossProduct',            [ Vector3(), Vector3() ], Vector3();
        _try_affix_and_export 'Vector3Perpendicular',           [ Vector3() ],                                                     Vector3();
        _try_affix_and_export 'Vector3Length',                  [ Vector3() ],                                                     Float;
        _try_affix_and_export 'Vector3LengthSqr',               [ Vector3() ],                                                     Float;
        _try_affix_and_export 'Vector3DotProduct',              [ Vector3(), Vector3() ],                                          Float;
        _try_affix_and_export 'Vector3Distance',                [ Vector3(), Vector3() ],                                          Float;
        _try_affix_and_export 'Vector3DistanceSqr',             [ Vector3(), Vector3() ],                                          Float;
        _try_affix_and_export 'Vector3Angle',                   [ Vector3(), Vector3() ],                                          Float;
        _try_affix_and_export 'Vector3Negate',                  [ Vector3() ],                                                     Vector3();
        _try_affix_and_export 'Vector3Divide',                  [ Vector3(), Vector3() ],                                          Vector3();
        _try_affix_and_export 'Vector3Normalize',               [ Vector3() ],                                                     Vector3();
        _try_affix_and_export 'Vector3Project',                 [ Vector3(), Vector3() ],                                          Vector3();
        _try_affix_and_export 'Vector3Reject',                  [ Vector3(), Vector3() ],                                          Vector3();
        _try_affix_and_export 'Vector3Transform',               [ Vector3(), Matrix() ],                                           Vector3();
        _try_affix_and_export 'Vector3RotateByQuaternion',      [ Vector3(), Quaternion() ],                                       Vector3();
        _try_affix_and_export 'Vector3RotateByAxisAngle',       [ Vector3(), Vector3(), Float ],                                   Vector3();
        _try_affix_and_export 'Vector3MoveTowards',             [ Vector3(), Vector3(), Float ],                                   Vector3();
        _try_affix_and_export 'Vector3Lerp',                    [ Vector3(), Vector3(), Float ],                                   Vector3();
        _try_affix_and_export 'Vector3CubicHermite',            [ Vector3(), Vector3(), Vector3(), Vector3(), Float ],             Vector3();
        _try_affix_and_export 'Vector3Reflect',                 [ Vector3(), Vector3() ],                                          Vector3();
        _try_affix_and_export 'Vector3Min',                     [ Vector3(), Vector3() ],                                          Vector3();
        _try_affix_and_export 'Vector3Max',                     [ Vector3(), Vector3() ],                                          Vector3();
        _try_affix_and_export 'Vector3Barycenter',              [ Vector3(), Vector3(), Vector3(), Vector3() ],                    Vector3();
        _try_affix_and_export 'Vector3Unproject',               [ Vector3(), Matrix(), Matrix() ],                                 Vector3();
        _try_affix_and_export 'Vector3ToFloatV',                [ Vector3() ],                                                     float3();
        _try_affix_and_export 'Vector3Invert',                  [ Vector3() ],                                                     Vector3();
        _try_affix_and_export 'Vector3Clamp',                   [ Vector3(), Vector3(), Vector3() ],                               Vector3();
        _try_affix_and_export 'Vector3ClampValue',              [ Vector3(), Float, Float ],                                       Vector3();
        _try_affix_and_export 'Vector3Equals',                  [ Vector3(), Vector3() ],                                          Int;
        _try_affix_and_export 'Vector3Refract',                 [ Vector3(), Vector3(), Float ],                                   Vector3();
        _try_affix_and_export 'Vector4Zero',                    [],                                                                Vector4();
        _try_affix_and_export 'Vector4One',                     [],                                                                Vector4();
        _try_affix_and_export 'Vector4Add',                     [ Vector4(), Vector4() ],                                          Vector4();
        _try_affix_and_export 'Vector4AddValue',                [ Vector4(), Float ],                                              Vector4();
        _try_affix_and_export 'Vector4Subtract',                [ Vector4(), Vector4() ],                                          Vector4();
        _try_affix_and_export 'Vector4SubtractValue',           [ Vector4(), Float ],                                              Vector4();
        _try_affix_and_export 'Vector4Length',                  [ Vector4() ],                                                     Float;
        _try_affix_and_export 'Vector4LengthSqr',               [ Vector4() ],                                                     Float;
        _try_affix_and_export 'Vector4DotProduct',              [ Vector4(), Vector4() ],                                          Float;
        _try_affix_and_export 'Vector4Distance',                [ Vector4(), Vector4() ],                                          Float;
        _try_affix_and_export 'Vector4DistanceSqr',             [ Vector4(), Vector4() ],                                          Float;
        _try_affix_and_export 'Vector4Scale',                   [ Vector4(), Float ],                                              Vector4();
        _try_affix_and_export 'Vector4Multiply',                [ Vector4(), Vector4() ],                                          Vector4();
        _try_affix_and_export 'Vector4Negate',                  [ Vector4() ],                                                     Vector4();
        _try_affix_and_export 'Vector4Divide',                  [ Vector4(), Vector4() ],                                          Vector4();
        _try_affix_and_export 'Vector4Normalize',               [ Vector4() ],                                                     Vector4();
        _try_affix_and_export 'Vector4Min',                     [ Vector4(), Vector4() ],                                          Vector4();
        _try_affix_and_export 'Vector4Max',                     [ Vector4(), Vector4() ],                                          Vector4();
        _try_affix_and_export 'Vector4Lerp',                    [ Vector4(), Vector4(), Float ],                                   Vector4();
        _try_affix_and_export 'Vector4MoveTowards',             [ Vector4(), Vector4(), Float ],                                   Vector4();
        _try_affix_and_export 'Vector4Invert',                  [ Vector4() ],                                                     Vector4();
        _try_affix_and_export 'Vector4Equals',                  [ Vector4(), Vector4() ],                                          Int;
        _try_affix_and_export 'MatrixDeterminant',              [ Matrix() ],                                                      Float;
        _try_affix_and_export 'MatrixTrace',                    [ Matrix() ],                                                      Float;
        _try_affix_and_export 'MatrixTranspose',                [ Matrix() ],                                                      Matrix();
        _try_affix_and_export 'MatrixInvert',                   [ Matrix() ],                                                      Matrix();
        _try_affix_and_export 'MatrixIdentity',                 [],                                                                Matrix();
        _try_affix_and_export 'MatrixAdd',                      [ Matrix(), Matrix() ],                                            Matrix();
        _try_affix_and_export 'MatrixSubtract',                 [ Matrix(), Matrix() ],                                            Matrix();
        _try_affix_and_export 'MatrixMultiply',                 [ Matrix(), Matrix() ],                                            Matrix();
        _try_affix_and_export 'MatrixMultiplyValue',            [ Matrix(), Float ],                                               Matrix();
        _try_affix_and_export 'MatrixTranslate',                [ Float, Float, Float ],                                           Matrix();
        _try_affix_and_export 'MatrixRotate',                   [ Vector3(), Float ],                                              Matrix();
        _try_affix_and_export 'MatrixRotateX',                  [Float],                                                           Matrix();
        _try_affix_and_export 'MatrixRotateY',                  [Float],                                                           Matrix();
        _try_affix_and_export 'MatrixRotateZ',                  [Float],                                                           Matrix();
        _try_affix_and_export 'MatrixRotateXYZ',                [ Vector3() ],                                                     Matrix();
        _try_affix_and_export 'MatrixRotateZYX',                [ Vector3() ],                                                     Matrix();
        _try_affix_and_export 'MatrixScale',                    [ Float, Float, Float ],                                           Matrix();
        _try_affix_and_export 'MatrixFrustum',                  [ Double, Double, Double, Double, Double, Double ],                Matrix();
        _try_affix_and_export 'MatrixPerspective',              [ Double, Double, Double, Double ],                                Matrix();
        _try_affix_and_export 'MatrixOrtho',                    [ Double, Double, Double, Double, Double, Double ],                Matrix();
        _try_affix_and_export 'MatrixLookAt',                   [ Vector3(), Vector3(), Vector3() ],                               Matrix();
        _try_affix_and_export 'MatrixToFloatV',                 [ Matrix() ],                                                      float16();
        _try_affix_and_export 'QuaternionAdd',                  [ Quaternion(), Quaternion() ],                                    Quaternion();
        _try_affix_and_export 'QuaternionAddValue',             [ Quaternion(), Float ],                                           Quaternion();
        _try_affix_and_export 'QuaternionSubtract',             [ Quaternion(), Quaternion() ],                                    Quaternion();
        _try_affix_and_export 'QuaternionSubtractValue',        [ Quaternion(), Float ],                                           Quaternion();
        _try_affix_and_export 'QuaternionIdentity',             [],                                                                Quaternion();
        _try_affix_and_export 'QuaternionLength',               [ Quaternion() ],                                                  Float;
        _try_affix_and_export 'QuaternionNormalize',            [ Quaternion() ],                                                  Quaternion();
        _try_affix_and_export 'QuaternionInvert',               [ Quaternion() ],                                                  Quaternion();
        _try_affix_and_export 'QuaternionMultiply',             [ Quaternion(), Quaternion() ],                                    Quaternion();
        _try_affix_and_export 'QuaternionScale',                [ Quaternion(), Float ],                                           Quaternion();
        _try_affix_and_export 'QuaternionDivide',               [ Quaternion(), Quaternion() ],                                    Quaternion();
        _try_affix_and_export 'QuaternionLerp',                 [ Quaternion(), Quaternion(), Float ],                             Quaternion();
        _try_affix_and_export 'QuaternionNlerp',                [ Quaternion(), Quaternion(), Float ],                             Quaternion();
        _try_affix_and_export 'QuaternionSlerp',                [ Quaternion(), Quaternion(), Float ],                             Quaternion();
        _try_affix_and_export 'QuaternionCubicHermiteSpline',   [ Quaternion(), Quaternion(), Quaternion(), Quaternion(), Float ], Quaternion();
        _try_affix_and_export 'QuaternionFromVector3ToVector3', [ Vector3(), Vector3() ],                                          Quaternion();
        _try_affix_and_export 'QuaternionFromMatrix',           [ Matrix() ],                                                      Quaternion();
        _try_affix_and_export 'QuaternionToMatrix',             [ Quaternion() ],                                                  Matrix();
        _try_affix_and_export 'QuaternionFromAxisAngle',        [ Vector3(), Float ],                                              Quaternion();
        _try_affix_and_export 'QuaternionFromEuler',            [ Float, Float, Float ],                                           Quaternion();
        _try_affix_and_export 'QuaternionToEuler',              [ Quaternion() ],                                                  Vector3();
        _try_affix_and_export 'QuaternionTransform',            [ Quaternion(), Matrix() ],                                        Quaternion();
        _try_affix_and_export 'QuaternionEquals',               [ Quaternion(), Quaternion() ],                                    Int;
        _try_affix_and_export 'MatrixCompose',                  [ Vector3(), Quaternion(), Vector3() ],                            Matrix();

        # Pointer-output helpers: Affix binds the raw pointer signatures and
        # the Perl wrappers below copy results into ordinary hash references.
        affix(
            _raylib_lib_path(),
            [ 'Vector3OrthoNormalize' => '_raw_Vector3OrthoNormalize' ],
            [ Pointer [ Vector3() ], Pointer [ Vector3() ] ], Void
            ) or
            warn "Raylib: Vector3OrthoNormalize unavailable\n";
        affix(
            _raylib_lib_path(),
            [ 'QuaternionToAxisAngle' => '_raw_QuaternionToAxisAngle' ],
            [ Quaternion(), Pointer [ Vector3() ], Pointer [Float] ], Void
            ) or
            warn "Raylib: QuaternionToAxisAngle unavailable\n";
        affix(
            _raylib_lib_path(),
            [ 'MatrixDecompose' => '_raw_MatrixDecompose' ],
            [ Matrix(), Pointer [ Vector3() ], Pointer [ Quaternion() ], Pointer [ Vector3() ] ], Void
            ) or
            warn "Raylib: MatrixDecompose unavailable\n";

        sub Vector3OrthoNormalize ( $v1, $v2 ) {
            my $a  = Affix::malloc( Affix::sizeof( Vector3() ) );
            my $b  = Affix::malloc( Affix::sizeof( Vector3() ) );
            my $ok = eval {
                my $x = Affix::cast( $a, Vector3() );
                my $y = Affix::cast( $b, Vector3() );
                $x->{x} = $v1->{x} // 0;
                $x->{y} = $v1->{y} // 0;
                $x->{z} = $v1->{z} // 0;
                $y->{x} = $v2->{x} // 0;
                $y->{y} = $v2->{y} // 0;
                $y->{z} = $v2->{z} // 0;
                _raw_Vector3OrthoNormalize( $a, $b );
                $v1->{x} = 0 + $x->{x};
                $v1->{y} = 0 + $x->{y};
                $v1->{z} = 0 + $x->{z};
                $v2->{x} = 0 + $y->{x};
                $v2->{y} = 0 + $y->{y};
                $v2->{z} = 0 + $y->{z};
                1;
            };
            my $err = $@;
            Affix::free($a);
            Affix::free($b);
            die $err unless $ok;
            return ( $v1, $v2 );
        }

        sub QuaternionToAxisAngle ($q) {
            my $ap = Affix::malloc( Affix::sizeof( Vector3() ) );
            my $aa = Affix::malloc( Affix::sizeof(Float) );
            my $res;
            my $ok = eval {
                my $angle = Affix::cast( $aa, Affix::Pointer( [ Affix::Float() ] ) );
                _raw_QuaternionToAxisAngle( $q, $ap, $angle );
                my $axis = Affix::cast( $ap, Vector3() );
                $res = { axis => { x => 0 + $axis->{x}, y => 0 + $axis->{y}, z => 0 + $axis->{z} }, angle => 0 + $$angle };
                1;
            };
            my $err = $@;
            Affix::free($ap);
            Affix::free($aa);
            die $err unless $ok;
            return $res;
        }

        sub MatrixDecompose ($m) {
            my $tp = Affix::malloc( Affix::sizeof( Vector3() ) );
            my $rp = Affix::malloc( Affix::sizeof( Quaternion() ) );
            my $sp = Affix::malloc( Affix::sizeof( Vector3() ) );
            my $res;
            my $ok = eval {
                _raw_MatrixDecompose( $m, $tp, $rp, $sp );
                my $t = Affix::cast( $tp, Vector3() );
                my $r = Affix::cast( $rp, Quaternion() );
                my $s = Affix::cast( $sp, Vector3() );
                $res = {
                    translation => { x => 0 + $t->{x}, y => 0 + $t->{y}, z => 0 + $t->{z} },
                    rotation    => { x => 0 + $r->{x}, y => 0 + $r->{y}, z => 0 + $r->{z}, w => 0 + $r->{w} },
                    scale       => { x => 0 + $s->{x}, y => 0 + $s->{y}, z => 0 + $s->{z} }
                };
                1;
            };
            my $err = $@;
            Affix::free($tp);
            Affix::free($rp);
            Affix::free($sp);
            die $err unless $ok;
            return $res;
        }
        _func_and_export( 'Vector3OrthoNormalize', \&Vector3OrthoNormalize );
        _func_and_export( 'QuaternionToAxisAngle', \&QuaternionToAxisAngle );
        _func_and_export( 'MatrixDecompose',       \&MatrixDecompose );
    }

=head2 C<:rcamera>

rcamera 6.0 helpers from C<rcamera.h>. Functions taking a C<Camera *> accept a Perl C<Camera3D> hash reference and copy
changes back into it.

=over

=item C<GetCameraForward($camera)>, C<GetCameraUp($camera)>, C<GetCameraRight($camera)>

Return the camera basis vectors.

=item C<CameraMoveForward($camera, $distance, $moveInWorldPlane)>

Move the camera forward or backward.

=item C<CameraMoveUp($camera, $distance)>

Move the camera up or down.

=item C<CameraMoveRight($camera, $distance, $moveInWorldPlane)>

Move the camera left or right.

=item C<CameraMoveToTarget($camera, $delta)>

Move the camera towards its target.

=item C<CameraYaw($camera, $angle, $rotateAroundTarget)>

Rotate the camera around its up vector.

=item C<CameraPitch($camera, $angle, $lockView, $rotateAroundTarget, $rotateUp)>

Rotate the camera around its right vector.

=item C<CameraRoll($camera, $angle)>

Rotate the camera around its forward vector.

=item C<GetCameraViewMatrix($camera)>, C<GetCameraProjectionMatrix($camera, $aspect)>

Return the camera view or projection matrix.

=back

=cut

    sub _rcamera() {
        state $done++ && return;
        affix( _raylib_lib_path(), [ 'GetCameraForward' => '_rc_GetCameraForward' ], [ Pointer [ Camera3D() ] ], Vector3() ) or
            warn "Raylib: GetCameraForward unavailable\n";
        affix( _raylib_lib_path(), [ 'GetCameraUp' => '_rc_GetCameraUp' ], [ Pointer [ Camera3D() ] ], Vector3() ) or
            warn "Raylib: GetCameraUp unavailable\n";
        affix( _raylib_lib_path(), [ 'GetCameraRight' => '_rc_GetCameraRight' ], [ Pointer [ Camera3D() ] ], Vector3() ) or
            warn "Raylib: GetCameraRight unavailable\n";
        affix( _raylib_lib_path(), [ 'CameraMoveForward' => '_rc_CameraMoveForward' ], [ Pointer [ Camera3D() ], Float, Bool ], Void ) or
            warn "Raylib: CameraMoveForward unavailable\n";
        affix( _raylib_lib_path(), [ 'CameraMoveUp' => '_rc_CameraMoveUp' ], [ Pointer [ Camera3D() ], Float ], Void ) or
            warn "Raylib: CameraMoveUp unavailable\n";
        affix( _raylib_lib_path(), [ 'CameraMoveRight' => '_rc_CameraMoveRight' ], [ Pointer [ Camera3D() ], Float, Bool ], Void ) or
            warn "Raylib: CameraMoveRight unavailable\n";
        affix( _raylib_lib_path(), [ 'CameraMoveToTarget' => '_rc_CameraMoveToTarget' ], [ Pointer [ Camera3D() ], Float ], Void ) or
            warn "Raylib: CameraMoveToTarget unavailable\n";
        affix( _raylib_lib_path(), [ 'CameraYaw' => '_rc_CameraYaw' ], [ Pointer [ Camera3D() ], Float, Bool ], Void ) or
            warn "Raylib: CameraYaw unavailable\n";
        affix( _raylib_lib_path(), [ 'CameraPitch' => '_rc_CameraPitch' ], [ Pointer [ Camera3D() ], Float, Bool, Bool, Bool ], Void ) or
            warn "Raylib: CameraPitch unavailable\n";
        affix( _raylib_lib_path(), [ 'CameraRoll' => '_rc_CameraRoll' ], [ Pointer [ Camera3D() ], Float ], Void ) or
            warn "Raylib: CameraRoll unavailable\n";
        affix( _raylib_lib_path(), [ 'GetCameraViewMatrix' => '_rc_GetCameraViewMatrix' ], [ Pointer [ Camera3D() ] ], Matrix() ) or
            warn "Raylib: GetCameraViewMatrix unavailable\n";
        affix( _raylib_lib_path(), [ 'GetCameraProjectionMatrix' => '_rc_GetCameraProjectionMatrix' ], [ Pointer [ Camera3D() ], Float ], Matrix() )
            or
            warn "Raylib: GetCameraProjectionMatrix unavailable\n";

        sub GetCameraForward ($camera) {
            my $v = _rc_GetCameraForward( _camera3d_ptr($camera) );
            return { x => $v->{x}, y => $v->{y}, z => $v->{z} };
        }

        sub GetCameraUp ($camera) {
            my $v = _rc_GetCameraUp( _camera3d_ptr($camera) );
            return { x => $v->{x}, y => $v->{y}, z => $v->{z} };
        }

        sub GetCameraRight ($camera) {
            my $v = _rc_GetCameraRight( _camera3d_ptr($camera) );
            return { x => $v->{x}, y => $v->{y}, z => $v->{z} };
        }

        sub CameraMoveForward ( $camera, $distance, $moveInWorldPlane ) {
            my $p = _camera3d_ptr($camera);
            _rc_CameraMoveForward( $p, $distance, $moveInWorldPlane ? 1 : 0 );
            return _sync_camera3d( $camera, $p );
        }

        sub CameraMoveUp ( $camera, $distance ) {
            my $p = _camera3d_ptr($camera);
            _rc_CameraMoveUp( $p, $distance );
            return _sync_camera3d( $camera, $p );
        }

        sub CameraMoveRight ( $camera, $distance, $moveInWorldPlane ) {
            my $p = _camera3d_ptr($camera);
            _rc_CameraMoveRight( $p, $distance, $moveInWorldPlane ? 1 : 0 );
            return _sync_camera3d( $camera, $p );
        }

        sub CameraMoveToTarget ( $camera, $delta ) {
            my $p = _camera3d_ptr($camera);
            _rc_CameraMoveToTarget( $p, $delta );
            return _sync_camera3d( $camera, $p );
        }

        sub CameraYaw ( $camera, $angle, $rotateAroundTarget ) {
            my $p = _camera3d_ptr($camera);
            _rc_CameraYaw( $p, $angle, $rotateAroundTarget ? 1 : 0 );
            return _sync_camera3d( $camera, $p );
        }

        sub CameraPitch ( $camera, $angle, $lockView, $rotateAroundTarget, $rotateUp ) {
            my $p = _camera3d_ptr($camera);
            _rc_CameraPitch( $p, $angle, $lockView ? 1 : 0, $rotateAroundTarget ? 1 : 0, $rotateUp ? 1 : 0 );
            return _sync_camera3d( $camera, $p );
        }

        sub CameraRoll ( $camera, $angle ) {
            my $p = _camera3d_ptr($camera);
            _rc_CameraRoll( $p, $angle );
            return _sync_camera3d( $camera, $p );
        }

        sub GetCameraViewMatrix ($camera) {
            my $m    = _rc_GetCameraViewMatrix( _camera3d_ptr($camera) );
            my %copy = %$m;
            return \%copy;
        }

        sub GetCameraProjectionMatrix ( $camera, $aspect ) {
            my $m    = _rc_GetCameraProjectionMatrix( _camera3d_ptr($camera), $aspect );
            my %copy = %$m;
            return \%copy;
        }
        _func_and_export( 'GetCameraForward',          \&GetCameraForward );
        _func_and_export( 'GetCameraUp',               \&GetCameraUp );
        _func_and_export( 'GetCameraRight',            \&GetCameraRight );
        _func_and_export( 'CameraMoveForward',         \&CameraMoveForward );
        _func_and_export( 'CameraMoveUp',              \&CameraMoveUp );
        _func_and_export( 'CameraMoveRight',           \&CameraMoveRight );
        _func_and_export( 'CameraMoveToTarget',        \&CameraMoveToTarget );
        _func_and_export( 'CameraYaw',                 \&CameraYaw );
        _func_and_export( 'CameraPitch',               \&CameraPitch );
        _func_and_export( 'CameraRoll',                \&CameraRoll );
        _func_and_export( 'GetCameraViewMatrix',       \&GetCameraViewMatrix );
        _func_and_export( 'GetCameraProjectionMatrix', \&GetCameraProjectionMatrix );
    }

=head2 C<:rlgl>

Low-level rlgl bindings and constants from raylib 6.0 C<rlgl.h>.

=cut

    sub _rlgl() {
        state $done++ && return;
        use constant {
            RL_TEXTURE_WRAP_S                         => 0x2802,
            RL_TEXTURE_WRAP_T                         => 0x2803,
            RL_TEXTURE_MAG_FILTER                     => 0x2800,
            RL_TEXTURE_MIN_FILTER                     => 0x2801,
            RL_TEXTURE_FILTER_NEAREST                 => 0x2600,
            RL_TEXTURE_FILTER_LINEAR                  => 0x2601,
            RL_TEXTURE_FILTER_MIP_NEAREST             => 0x2700,
            RL_TEXTURE_FILTER_NEAREST_MIP_LINEAR      => 0x2702,
            RL_TEXTURE_FILTER_LINEAR_MIP_NEAREST      => 0x2701,
            RL_TEXTURE_FILTER_MIP_LINEAR              => 0x2703,
            RL_TEXTURE_FILTER_ANISOTROPIC             => 0x3000,
            RL_TEXTURE_MIPMAP_BIAS_RATIO              => 0x4000,
            RL_TEXTURE_WRAP_REPEAT                    => 0x2901,
            RL_TEXTURE_WRAP_CLAMP                     => 0x812F,
            RL_TEXTURE_WRAP_MIRROR_REPEAT             => 0x8370,
            RL_TEXTURE_WRAP_MIRROR_CLAMP              => 0x8742,
            RL_MODELVIEW                              => 0x1700,
            RL_PROJECTION                             => 0x1701,
            RL_TEXTURE                                => 0x1702,
            RL_LINES                                  => 0x0001,
            RL_TRIANGLES                              => 0x0004,
            RL_QUADS                                  => 0x0007,
            RL_UNSIGNED_BYTE                          => 0x1401,
            RL_FLOAT                                  => 0x1406,
            RL_STREAM_DRAW                            => 0x88E0,
            RL_STREAM_READ                            => 0x88E1,
            RL_STREAM_COPY                            => 0x88E2,
            RL_STATIC_DRAW                            => 0x88E4,
            RL_STATIC_READ                            => 0x88E5,
            RL_STATIC_COPY                            => 0x88E6,
            RL_DYNAMIC_DRAW                           => 0x88E8,
            RL_DYNAMIC_READ                           => 0x88E9,
            RL_DYNAMIC_COPY                           => 0x88EA,
            RL_FRAGMENT_SHADER                        => 0x8B30,
            RL_VERTEX_SHADER                          => 0x8B31,
            RL_COMPUTE_SHADER                         => 0x91B9,
            RL_ZERO                                   => 0,
            RL_ONE                                    => 1,
            RL_SRC_COLOR                              => 0x0300,
            RL_ONE_MINUS_SRC_COLOR                    => 0x0301,
            RL_SRC_ALPHA                              => 0x0302,
            RL_ONE_MINUS_SRC_ALPHA                    => 0x0303,
            RL_DST_ALPHA                              => 0x0304,
            RL_ONE_MINUS_DST_ALPHA                    => 0x0305,
            RL_DST_COLOR                              => 0x0306,
            RL_ONE_MINUS_DST_COLOR                    => 0x0307,
            RL_SRC_ALPHA_SATURATE                     => 0x0308,
            RL_CONSTANT_COLOR                         => 0x8001,
            RL_ONE_MINUS_CONSTANT_COLOR               => 0x8002,
            RL_CONSTANT_ALPHA                         => 0x8003,
            RL_ONE_MINUS_CONSTANT_ALPHA               => 0x8004,
            RL_FUNC_ADD                               => 0x8006,
            RL_MIN                                    => 0x8007,
            RL_MAX                                    => 0x8008,
            RL_FUNC_SUBTRACT                          => 0x800A,
            RL_FUNC_REVERSE_SUBTRACT                  => 0x800B,
            RL_BLEND_EQUATION                         => 0x8009,
            RL_BLEND_EQUATION_RGB                     => 0x8009,
            RL_BLEND_EQUATION_ALPHA                   => 0x883D,
            RL_BLEND_DST_RGB                          => 0x80C8,
            RL_BLEND_SRC_RGB                          => 0x80C9,
            RL_BLEND_DST_ALPHA                        => 0x80CA,
            RL_BLEND_SRC_ALPHA                        => 0x80CB,
            RL_BLEND_COLOR                            => 0x8005,
            RL_READ_FRAMEBUFFER                       => 0x8CA8,
            RL_DRAW_FRAMEBUFFER                       => 0x8CA9,
            RL_DEFAULT_SHADER_ATTRIB_LOCATION_TANGENT => 4
        };

        # Legacy RLGL_* aliases used by older raylib examples.
        use constant {
            RLGL_ZERO                  => RL_ZERO(),
            RLGL_ONE                   => RL_ONE(),
            RLGL_SRC_COLOR             => RL_SRC_COLOR(),
            RLGL_ONE_MINUS_SRC_COLOR   => RL_ONE_MINUS_SRC_COLOR(),
            RLGL_SRC_ALPHA             => RL_SRC_ALPHA(),
            RLGL_ONE_MINUS_SRC_ALPHA   => RL_ONE_MINUS_SRC_ALPHA(),
            RLGL_DST_ALPHA             => RL_DST_ALPHA(),
            RLGL_ONE_MINUS_DST_ALPHA   => RL_ONE_MINUS_DST_ALPHA(),
            RLGL_DST_COLOR             => RL_DST_COLOR(),
            RLGL_ONE_MINUS_DST_COLOR   => RL_ONE_MINUS_DST_COLOR(),
            RLGL_FUNC_ADD              => RL_FUNC_ADD(),
            RLGL_MIN                   => RL_MIN(),
            RLGL_MAX                   => RL_MAX(),
            RLGL_FUNC_SUBTRACT         => RL_FUNC_SUBTRACT(),
            RLGL_FUNC_REVERSE_SUBTRACT => RL_FUNC_REVERSE_SUBTRACT()
        };
        push @{ $EXPORT_TAGS{rlgl} }, qw[
            RL_TEXTURE_WRAP_S RL_TEXTURE_WRAP_T RL_TEXTURE_MAG_FILTER RL_TEXTURE_MIN_FILTER
            RL_TEXTURE_FILTER_NEAREST RL_TEXTURE_FILTER_LINEAR RL_TEXTURE_FILTER_MIP_NEAREST
            RL_TEXTURE_FILTER_NEAREST_MIP_LINEAR RL_TEXTURE_FILTER_LINEAR_MIP_NEAREST
            RL_TEXTURE_FILTER_MIP_LINEAR RL_TEXTURE_FILTER_ANISOTROPIC RL_TEXTURE_MIPMAP_BIAS_RATIO
            RL_TEXTURE_WRAP_REPEAT RL_TEXTURE_WRAP_CLAMP RL_TEXTURE_WRAP_MIRROR_REPEAT
            RL_TEXTURE_WRAP_MIRROR_CLAMP RL_MODELVIEW RL_PROJECTION RL_TEXTURE RL_LINES
            RL_TRIANGLES RL_QUADS RL_UNSIGNED_BYTE RL_FLOAT RL_STREAM_DRAW RL_STREAM_READ
            RL_STREAM_COPY RL_STATIC_DRAW RL_STATIC_READ RL_STATIC_COPY RL_DYNAMIC_DRAW
            RL_DYNAMIC_READ RL_DYNAMIC_COPY RL_FRAGMENT_SHADER RL_VERTEX_SHADER RL_COMPUTE_SHADER
            RL_ZERO RL_ONE RL_SRC_COLOR RL_ONE_MINUS_SRC_COLOR RL_SRC_ALPHA RL_ONE_MINUS_SRC_ALPHA
            RL_DST_ALPHA RL_ONE_MINUS_DST_ALPHA RL_DST_COLOR RL_ONE_MINUS_DST_COLOR
            RL_SRC_ALPHA_SATURATE RL_CONSTANT_COLOR RL_ONE_MINUS_CONSTANT_COLOR RL_CONSTANT_ALPHA
            RL_ONE_MINUS_CONSTANT_ALPHA RL_FUNC_ADD RL_MIN RL_MAX RL_FUNC_SUBTRACT
            RL_FUNC_REVERSE_SUBTRACT RL_BLEND_EQUATION RL_BLEND_EQUATION_RGB RL_BLEND_EQUATION_ALPHA
            RL_BLEND_DST_RGB RL_BLEND_SRC_RGB RL_BLEND_DST_ALPHA RL_BLEND_SRC_ALPHA RL_BLEND_COLOR
            RL_READ_FRAMEBUFFER RL_DRAW_FRAMEBUFFER RL_DEFAULT_SHADER_ATTRIB_LOCATION_TANGENT
            RLGL_ZERO RLGL_ONE RLGL_SRC_COLOR RLGL_ONE_MINUS_SRC_COLOR RLGL_SRC_ALPHA
            RLGL_ONE_MINUS_SRC_ALPHA RLGL_DST_ALPHA RLGL_ONE_MINUS_DST_ALPHA RLGL_DST_COLOR
            RLGL_ONE_MINUS_DST_COLOR RLGL_FUNC_ADD RLGL_MIN RLGL_MAX RLGL_FUNC_SUBTRACT
            RLGL_FUNC_REVERSE_SUBTRACT
        ];
        _try_affix_and_export rlMatrixMode                       => [Int], Void;
        _try_affix_and_export rlPushMatrix                       => [], Void;
        _try_affix_and_export rlPopMatrix                        => [], Void;
        _try_affix_and_export rlLoadIdentity                     => [], Void;
        _try_affix_and_export rlTranslatef                       => [ Float, Float, Float ], Void;
        _try_affix_and_export rlRotatef                          => [ Float, Float, Float, Float ], Void;
        _try_affix_and_export rlScalef                           => [ Float, Float, Float ], Void;
        _try_affix_and_export rlMultMatrixf                      => [ Pointer [Void] ], Void;
        _try_affix_and_export rlFrustum                          => [ Double, Double, Double, Double, Double, Double ], Void;
        _try_affix_and_export rlOrtho                            => [ Double, Double, Double, Double, Double, Double ], Void;
        _try_affix_and_export rlViewport                         => [ Int, Int, Int, Int ], Void;
        _try_affix_and_export rlSetClipPlanes                    => [ Double, Double ], Void;
        _try_affix_and_export rlGetCullDistanceNear              => [], Double;
        _try_affix_and_export rlGetCullDistanceFar               => [], Double;
        _try_affix_and_export rlBegin                            => [Int], Void;
        _try_affix_and_export rlEnd                              => [], Void;
        _try_affix_and_export rlVertex2i                         => [ Int, Int ],     Void;
        _try_affix_and_export rlVertex2f                         => [ Float, Float ], Void;
        _try_affix_and_export rlVertex3f                         => [ Float, Float, Float ], Void;
        _try_affix_and_export rlTexCoord2f                       => [ Float, Float ], Void;
        _try_affix_and_export rlNormal3f                         => [ Float, Float, Float ], Void;
        _try_affix_and_export rlColor4ub                         => [ UChar, UChar, UChar, UChar ], Void;
        _try_affix_and_export rlColor3f                          => [ Float, Float, Float ], Void;
        _try_affix_and_export rlColor4f                          => [ Float, Float, Float, Float ], Void;
        _try_affix_and_export rlEnableVertexArray                => [UInt], Bool;
        _try_affix_and_export rlDisableVertexArray               => [], Void;
        _try_affix_and_export rlEnableVertexBuffer               => [UInt], Void;
        _try_affix_and_export rlDisableVertexBuffer              => [], Void;
        _try_affix_and_export rlEnableVertexBufferElement        => [UInt], Void;
        _try_affix_and_export rlDisableVertexBufferElement       => [], Void;
        _try_affix_and_export rlEnableVertexAttribute            => [UInt], Void;
        _try_affix_and_export rlDisableVertexAttribute           => [UInt], Void;
        _try_affix_and_export rlEnableStatePointer               => [ Int, Pointer [Void] ], Void;
        _try_affix_and_export rlDisableStatePointer              => [Int],  Void;
        _try_affix_and_export rlActiveTextureSlot                => [Int],  Void;
        _try_affix_and_export rlEnableTexture                    => [UInt], Void;
        _try_affix_and_export rlDisableTexture                   => [], Void;
        _try_affix_and_export rlEnableTextureCubemap             => [UInt], Void;
        _try_affix_and_export rlDisableTextureCubemap            => [], Void;
        _try_affix_and_export rlTextureParameters                => [ UInt, Int, Int ], Void;
        _try_affix_and_export rlCubemapParameters                => [ UInt, Int, Int ], Void;
        _try_affix_and_export rlEnableShader                     => [UInt], Void;
        _try_affix_and_export rlDisableShader                    => [], Void;
        _try_affix_and_export rlEnableFramebuffer                => [UInt], Void;
        _try_affix_and_export rlDisableFramebuffer               => [], Void;
        _try_affix_and_export rlGetActiveFramebuffer             => [], UInt;
        _try_affix_and_export rlActiveDrawBuffers                => [Int], Void;
        _try_affix_and_export rlBlitFramebuffer                  => [ Int, Int, Int, Int, Int, Int, Int, Int, Int ], Void;
        _try_affix_and_export rlBindFramebuffer                  => [ UInt, UInt ], Void;
        _try_affix_and_export rlEnableColorBlend                 => [], Void;
        _try_affix_and_export rlDisableColorBlend                => [], Void;
        _try_affix_and_export rlEnableDepthTest                  => [], Void;
        _try_affix_and_export rlDisableDepthTest                 => [], Void;
        _try_affix_and_export rlEnableDepthMask                  => [], Void;
        _try_affix_and_export rlDisableDepthMask                 => [], Void;
        _try_affix_and_export rlEnableBackfaceCulling            => [], Void;
        _try_affix_and_export rlDisableBackfaceCulling           => [], Void;
        _try_affix_and_export rlColorMask                        => [ Bool, Bool, Bool, Bool ], Void;
        _try_affix_and_export rlSetCullFace                      => [Int], Void;
        _try_affix_and_export rlEnableScissorTest                => [], Void;
        _try_affix_and_export rlDisableScissorTest               => [], Void;
        _try_affix_and_export rlScissor                          => [ Int, Int, Int, Int ], Void;
        _try_affix_and_export rlEnablePointMode                  => [], Void;
        _try_affix_and_export rlDisablePointMode                 => [], Void;
        _try_affix_and_export rlEnableWireMode                   => [], Void;
        _try_affix_and_export rlDisableWireMode                  => [], Void;
        _try_affix_and_export rlSetLineWidth                     => [Float], Void;
        _try_affix_and_export rlGetLineWidth                     => [], Float;
        _try_affix_and_export rlSetPointSize                     => [Float], Void;
        _try_affix_and_export rlGetPointSize                     => [], Float;
        _try_affix_and_export rlEnableSmoothLines                => [], Void;
        _try_affix_and_export rlDisableSmoothLines               => [], Void;
        _try_affix_and_export rlEnableStereoRender               => [], Void;
        _try_affix_and_export rlDisableStereoRender              => [], Void;
        _try_affix_and_export rlIsStereoRenderEnabled            => [], Bool;
        _try_affix_and_export rlClearColor                       => [ UChar, UChar, UChar, UChar ], Void;
        _try_affix_and_export rlClearScreenBuffers               => [], Void;
        _try_affix_and_export rlCheckErrors                      => [], Void;
        _try_affix_and_export rlSetBlendMode                     => [Int], Void;
        _try_affix_and_export rlSetBlendFactors                  => [ Int, Int, Int ], Void;
        _try_affix_and_export rlSetBlendFactorsSeparate          => [ Int, Int, Int, Int, Int, Int ], Void;
        _try_affix_and_export rlglInit                           => [ Int, Int ], Void;
        _try_affix_and_export rlglClose                          => [], Void;
        _try_affix_and_export rlLoadExtensions                   => [ Pointer [Void] ], Void;
        _try_affix_and_export rlGetProcAddress                   => [String], Pointer [Void];
        _try_affix_and_export rlGetVersion                       => [], Int;
        _try_affix_and_export rlSetFramebufferWidth              => [Int], Void;
        _try_affix_and_export rlGetFramebufferWidth              => [], Int;
        _try_affix_and_export rlSetFramebufferHeight             => [Int], Void;
        _try_affix_and_export rlGetFramebufferHeight             => [], Int;
        _try_affix_and_export rlGetTextureIdDefault              => [], UInt;
        _try_affix_and_export rlGetShaderIdDefault               => [], UInt;
        _try_affix_and_export rlGetShaderLocsDefault             => [], Pointer [Void];
        _try_affix_and_export rlLoadRenderBatch                  => [ Int, Int ], Pointer [Void];
        _try_affix_and_export rlUnloadRenderBatch                => [ Pointer [Void] ], Void;
        _try_affix_and_export rlDrawRenderBatch                  => [ Pointer [Void] ], Void;
        _try_affix_and_export rlSetRenderBatchActive             => [ Pointer [Void] ], Void;
        _try_affix_and_export rlDrawRenderBatchActive            => [], Void;
        _try_affix_and_export rlCheckRenderBatchLimit            => [Int],  Bool;
        _try_affix_and_export rlSetTexture                       => [UInt], Void;
        _try_affix_and_export rlLoadVertexArray                  => [], UInt;
        _try_affix_and_export rlLoadVertexBuffer                 => [ Pointer [Void], Int, Bool ], UInt;
        _try_affix_and_export rlLoadVertexBufferElement          => [ Pointer [Void], Int, Bool ], UInt;
        _try_affix_and_export rlUpdateVertexBuffer               => [ UInt, Pointer [Void], Int, Int ], Void;
        _try_affix_and_export rlUpdateVertexBufferElements       => [ UInt, Pointer [Void], Int, Int ], Void;
        _try_affix_and_export rlUnloadVertexArray                => [UInt], Void;
        _try_affix_and_export rlUnloadVertexBuffer               => [UInt], Void;
        _try_affix_and_export rlSetVertexAttribute               => [ UInt, Int, Int, Bool, Int, Pointer [Void] ], Void;
        _try_affix_and_export rlSetVertexAttributeDivisor        => [ UInt, Int ], Void;
        _try_affix_and_export rlSetVertexAttributeDefault        => [ Int, Pointer [Void], Int, Int ], Void;
        _try_affix_and_export rlDrawVertexArray                  => [ Int, Int ], Void;
        _try_affix_and_export rlDrawVertexArrayElements          => [ Int, Int, Pointer [Void] ], Void;
        _try_affix_and_export rlDrawVertexArrayInstanced         => [ Int, Int, Int ], Void;
        _try_affix_and_export rlDrawVertexArrayElementsInstanced => [ Int, Int, Pointer [Void], Int ], Void;
        _try_affix_and_export rlLoadTexture                      => [ Pointer [Void], Int, Int, Int, Int ], UInt;
        _try_affix_and_export rlLoadTextureDepth                 => [ Int, Int, Bool ], UInt;
        _try_affix_and_export rlLoadTextureCubemap               => [ Pointer [Void], Int, Int ], UInt;
        _try_affix_and_export rlUpdateTexture                    => [ UInt, Int, Int, Int, Int, Int, Pointer [Void] ], Void;
        _try_affix_and_export rlGetGlTextureFormats              => [ Int, Pointer [Void], Pointer [Void], Pointer [Void] ], Void;
        _try_affix_and_export rlGetPixelFormatName               => [Int],  Pointer [Void];
        _try_affix_and_export rlUnloadTexture                    => [UInt], Void;
        _try_affix_and_export rlGenTextureMipmaps                => [ UInt, Int, Int, Int, Pointer [Void] ], Void;
        _try_affix_and_export rlReadTexturePixels                => [ UInt, Int, Int, Int ], Pointer [Void];
        _try_affix_and_export rlReadScreenPixels                 => [ Int, Int ], Pointer [Void];
        _try_affix_and_export rlLoadFramebuffer                  => [], UInt;
        _try_affix_and_export rlResizeFramebuffer                => [ Int, Int ], Void;
        _try_affix_and_export rlCopyFramebuffer                  => [ Int, Int, Int, Int, Int, Pointer [Void] ], Void;
        _try_affix_and_export rlFramebufferAttach                => [ UInt, UInt, Int, Int, Int ], Void;
        _try_affix_and_export rlFramebufferComplete              => [UInt], Bool;
        _try_affix_and_export rlUnloadFramebuffer                => [UInt], Void;
        _try_affix_and_export rlLoadShader                       => [ String, Int ], UInt;
        _try_affix_and_export rlLoadShaderProgramEx              => [ UInt, UInt ],  UInt;
        _try_affix_and_export rlLoadShaderProgramCompute         => [UInt], UInt;
        _try_affix_and_export rlUnloadShader                     => [UInt], Void;

        # 6.5-dev helper names; absent from raylib 6.0, kept for source compatibility.
        _try_affix_and_export rlLoadShaderCode            => [ Pointer [Void], Pointer [Void] ], UInt;
        _try_affix_and_export rlCompileShader             => [ Pointer [Void], Int ], UInt;
        _try_affix_and_export rlLoadShaderProgram         => [ UInt, UInt ], UInt;
        _try_affix_and_export rlUnloadShaderProgram       => [UInt], Void;
        _try_affix_and_export rlGetLocationUniform        => [ UInt, Pointer [Void] ], Int;
        _try_affix_and_export rlGetLocationAttrib         => [ UInt, Pointer [Void] ], Int;
        _try_affix_and_export rlSetUniform                => [ Int, Pointer [Void], Int, Int ], Void;
        _try_affix_and_export rlSetUniformMatrix          => [ Int, Matrix() ], Void;
        _try_affix_and_export rlSetUniformMatrices        => [ Int, Pointer [Void], Int ], Void;
        _try_affix_and_export rlSetUniformSampler         => [ Int, UInt ], Void;
        _try_affix_and_export rlSetShader                 => [ UInt, Pointer [Void] ], Void;
        _try_affix_and_export rlLoadComputeShaderProgram  => [UInt], UInt;
        _try_affix_and_export rlComputeShaderDispatch     => [ UInt, UInt, UInt ], Void;
        _try_affix_and_export rlLoadShaderBuffer          => [ ULongLong, Pointer [Void], Int ], UInt;
        _try_affix_and_export rlUnloadShaderBuffer        => [UInt], Void;
        _try_affix_and_export rlUpdateShaderBuffer        => [ UInt, Pointer [Void], ULongLong, ULongLong ], Void;
        _try_affix_and_export rlBindShaderBuffer          => [ UInt, UInt ], Void;
        _try_affix_and_export rlReadShaderBuffer          => [ UInt, Pointer [Void], ULongLong, ULongLong ], Void;
        _try_affix_and_export rlCopyShaderBuffer          => [ UInt, UInt, ULongLong, ULongLong, ULongLong ], Void;
        _try_affix_and_export rlGetShaderBufferSize       => [UInt], ULongLong;
        _try_affix_and_export rlBindImageTexture          => [ UInt, UInt, Int, Bool ], Void;
        _try_affix_and_export rlGetMatrixModelview        => [], Matrix();
        _try_affix_and_export rlGetMatrixProjection       => [], Matrix();
        _try_affix_and_export rlGetMatrixTransform        => [], Matrix();
        _try_affix_and_export rlGetMatrixProjectionStereo => [Int], Matrix();
        _try_affix_and_export rlGetMatrixViewOffsetStereo => [Int], Matrix();
        _try_affix_and_export rlSetMatrixProjection       => [ Matrix() ], Void;
        _try_affix_and_export rlSetMatrixModelview        => [ Matrix() ], Void;
        _try_affix_and_export rlSetMatrixProjectionStereo => [ Matrix(), Matrix() ], Void;
        _try_affix_and_export rlSetMatrixViewOffsetStereo => [ Matrix(), Matrix() ], Void;
        _try_affix_and_export rlLoadDrawCube              => [], Void;
        _try_affix_and_export rlLoadDrawQuad              => [], Void;
    }

=head1 SEE ALSO

L<Affix>, L<SDL3>, L<https://www.raylib.com/>

=cut

    # TODO:
    sub _gui { }
}
1;
