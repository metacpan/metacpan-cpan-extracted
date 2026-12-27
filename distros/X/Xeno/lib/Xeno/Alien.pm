use v5.40;
use experimental qw[class builtin];
#
class Xeno::Alien v0.0.3 {
    use builtin qw[blessed];
    use Xeno;
    use Xeno::ABI;
    use Xeno::Util;
    #
    field $spec    : param : reader;
    field $xeno    : param : reader = undef;
    field $abi     : param : reader = undef;
    field $receipt : param = undef;
    #
    ADJUST {
        $xeno //= Xeno->default;
        $abi  //= $xeno->perl_abi;
        die "Xeno::Alien requires 'spec'\n" unless defined $spec && "$spec" ne '';
    }

    sub import ( $class, @args ) {
        return unless $class eq __PACKAGE__ && @args;
        my $caller = caller(0);
        my $spec   = shift @args;
        die "use Xeno::Alien '<spec>' requires a non-empty spec string\n" unless defined $spec && !ref($spec) && $spec ne '';
        my %opts = ( @args == 1 && ref( $args[0] ) eq 'HASH' ) ? $args[0]->%* : @args;
        no strict 'refs';
        push @{"${caller}::ISA"}, $class unless $caller->isa($class);
        *{"${caller}::xeno_spec"} = sub ($c) {$spec};

        if ( exists $opts{xeno} ) {
            my $x = delete $opts{xeno};
            *{"${caller}::xeno_instance"} = sub ($c) { ref($x) eq 'CODE' ? $x->($c) : $x };
        }
        elsif ( my @xeno_keys = grep { exists $opts{$_} } qw[store target_abi host_abi no_system dist_dirs xeno_dirs repo_dir repo probe_opts] ) {
            my %xopts = map { $_ => $opts{$_} } @xeno_keys;
            *{"${caller}::xeno_instance"} = sub ($c) {
                state $inst;
                return $inst //= Xeno->new(%xopts);
            };
        }
        if ( exists $opts{abi} ) {
            my $a = delete $opts{abi};
            *{"${caller}::xeno_abi"} = sub ($c) {
                return $a->($c) if ref($a) eq 'CODE';
                return $a       if $a isa Xeno::ABI;
                return Xeno::ABI->parse($a);
            };
        }
        if ( exists $opts{inline_auto_include} ) {
            my $inc  = delete $opts{inline_auto_include};
            my @list = ref($inc) eq 'ARRAY' ? @$inc : ($inc);
            *{"${caller}::inline_auto_include"} = sub ($c) { [@list] };
        }
        return;
    }

    # Subclasses override xeno_spec() (and optionally xeno_instance() / xeno_abi())
    sub xeno_spec     ($class) { die "$class must override xeno_spec()\n" }
    sub xeno_instance ($class) { Xeno->default }
    sub xeno_abi      ($class) { $class->xeno_instance->perl_abi }

    sub for ( $class, $spec, %opts ) {
        return $class->new( spec => $spec, %opts );
    }

    sub _self_or_new ($inv) {
        return $inv if blessed($inv) && $inv isa Xeno::Alien;
        state %by_class;
        return $by_class{$inv} if defined $by_class{$inv};
        my %args = ( spec => $inv->xeno_spec, xeno => $inv->xeno_instance, abi => $inv->xeno_abi );
        my $obj  = eval { $inv->new(%args) };
        if ( !defined $obj || !( $obj isa Xeno::Alien ) ) {
            $obj = __PACKAGE__->new(%args);
        }
        return $by_class{$inv} = $obj;
    }

    method _resolve () {
        return $receipt //= scalar $xeno->resolve( $spec, abi => $abi );
    }

    method _proj_opts (%extra) {
        my $msvc = ( $abi->is_windows && !$abi->is_mingw ) ? true : false;
        return ( msvc => $msvc, os => $abi->os, %extra );
    }
    sub receipt  ($inv) { _self_or_new($inv)->_resolve }
    sub version  ($inv) { _self_or_new($inv)->_resolve->version }
    sub dist_dir ($inv) { _self_or_new($inv)->_resolve->prefix }

    sub install_type ( $inv, $type = undef ) {
        my $it = _self_or_new($inv)->_resolve->source eq 'sandbox' ? 'share' : 'system';
        return ( $it eq $type ? true : false ) if defined $type;
        return $it;
    }
    sub is_system         ($inv) { _self_or_new($inv)->_resolve->source eq 'system'  ? true : false }
    sub is_share          ($inv) { _self_or_new($inv)->_resolve->source eq 'sandbox' ? true : false }
    sub is_system_install ($inv) { is_system($inv) }
    sub is_share_install  ($inv) { is_share($inv) }

    sub version_cmp ( $inv, $a, $b ) {
        require Xeno::Version;
        my $va = eval { Xeno::Version->parse( Xeno::Version->normalize_distro($a) // $a ) };
        my $vb = eval { Xeno::Version->parse( Xeno::Version->normalize_distro($b) // $b ) };
        return Xeno::Version::compare( $va, $vb ) if defined($va) && defined($vb);
        return ( $a // '' ) cmp ( $b // '' );
    }

    sub atleast_version ( $inv, $want ) {
        my $got = _self_or_new($inv)->_resolve->version;
        return false unless defined $got && $got ne '';
        return version_cmp( $inv, $got, $want ) >= 0 ? true : false;
    }

    sub exact_version ( $inv, $want ) {
        my $got = _self_or_new($inv)->_resolve->version;
        return false unless defined $got && $got ne '';
        return version_cmp( $inv, $got, $want ) == 0 ? true : false;
    }

    sub max_version ( $inv, $want ) {
        my $got = _self_or_new($inv)->_resolve->version;
        return false unless defined $got && $got ne '';
        return version_cmp( $inv, $got, $want ) <= 0 ? true : false;
    }

    sub cflags ($inv) {
        my $s = _self_or_new($inv);
        return $s->_resolve->cflags_string( $s->_proj_opts );
    }

    sub cflags_static ($inv) {
        my $s = _self_or_new($inv);
        return $s->_resolve->cflags_string( $s->_proj_opts( static => true ) );
    }

    sub libs ($inv) {
        my $s = _self_or_new($inv);
        return $s->_resolve->libs_string( $s->_proj_opts );
    }

    sub libs_static ($inv) {
        my $s = _self_or_new($inv);
        return $s->_resolve->libs_string( $s->_proj_opts( static => true ) );
    }
    sub dynamic_libs ($inv) { _self_or_new($inv)->_resolve->ffi_libs }
    sub bin_dir      ($inv) { _self_or_new($inv)->_resolve->bin_dirs }

    sub dynamic_dir ($inv) {
        my $r    = _self_or_new($inv)->_resolve;
        my @libs = $r->ffi_libs;
        if (@libs) {
            require File::Basename;
            return Xeno::Util::dedup_first( map { File::Basename::dirname($_) } @libs );
        }
        return $r->lib_dirs;
    }

    sub rpath ($inv) {
        my $s = _self_or_new($inv);
        my $r = $s->_resolve;
        return () if $s->abi->is_windows;
        return $r->source eq 'sandbox' ? $r->lib_dirs : ();
    }
    sub inline_auto_include ($inv) { [] }
    sub alien_helper        ($inv) { {} }

    sub alt_names ($inv) {
        my %c     = _self_or_new($inv)->_resolve->components;
        my @names = sort keys %c;
        return @names;
    }

    sub alt_exists ( $inv, $alt_name ) {
        my %c = _self_or_new($inv)->_resolve->components;
        return exists $c{$alt_name} ? true : false;
    }

    sub alt ( $inv, $alt_name ) {
        my $s      = _self_or_new($inv);
        my $r      = $s->_resolve;
        my $sliced = $r->for_components($alt_name);
        return __PACKAGE__->new( spec => $s->spec . '/' . $alt_name, xeno => $s->xeno, abi => $s->abi, receipt => $sliced );
    }

    method _probe_system () {
        require Xeno::Spec;
        my $res = $xeno->_make_resolver( abi => $abi );
        my $hit = $res->probe_satisfied( Xeno::Spec->parse($spec), $abi );
        if ( defined $hit && $hit->source eq 'system' ) {
            $receipt = $hit;
            return 'system';
        }
        return 'share';
    }

    method _apply_to_alien_build ($build) {
        my $r          = $self->_resolve;
        my %p          = $self->_proj_opts;
        my $rp         = $build->runtime_prop;
        my $old_prefix = ( $r->source eq 'sandbox' ) ? $r->prefix : undef;
        my $new_prefix = $rp->{prefix};
        my $fix        = sub ($str) {
            return $str unless defined($str) && defined($old_prefix) && defined($new_prefix) && $old_prefix ne '';
            ( my $fwd = $old_prefix ) =~ s{\\}{/}g;
            $str                      =~ s{\Q$old_prefix\E}{$new_prefix}g;
            $str                      =~ s{\Q$fwd\E}{$new_prefix}g if $fwd ne $old_prefix;
            return $str;
        };
        $rp->{version}       = $r->version;
        $rp->{cflags}        = $fix->( $r->cflags_string(%p) );
        $rp->{cflags_static} = $fix->( $r->cflags_string( %p, static => true ) );
        $rp->{libs}          = $fix->( $r->libs_string(%p) );
        $rp->{libs_static}   = $fix->( $r->libs_string( %p, static => true ) );
        return $rp;
    }

    sub alien_probe ( $inv, $build = undef ) {
        return _self_or_new($inv)->_probe_system;
    }

    sub alien_download ( $inv, $build ) {
        require Cwd;
        my $r = _self_or_new($inv)->_resolve;
        Xeno::Util::write_text( 'xeno-source.ok', "ok\n" );
        $r->write_file('xeno-receipt.json');
        $build->install_prop->{download_detail}{ Cwd::getcwd() } = { protocol => 'file' };
        return $r;
    }

    sub alien_extract ( $inv, $build, $src ) {
        Xeno::Util::copy_tree( $src, '.' );
        return;
    }

    sub alien_build ( $inv, $build ) {
        my $r = _self_or_new($inv)->_resolve;
        Xeno::Util::copy_tree( $r->prefix, $build->install_prop->{stage} ) if defined $r->prefix && -d $r->prefix;
        return $r;
    }

    sub alien_gather ( $inv, $build ) {
        return _self_or_new($inv)->_apply_to_alien_build($build);
    }

    sub bind_alienfile ( $inv, $pkg = undef ) {
        my $s = _self_or_new($inv);
        $pkg //= caller(0);
        my $meta = $pkg->can('meta') ? $pkg->meta : undef;
        die "bind_alienfile() must be called after 'use alienfile;'\n" unless $meta && ( ref($meta) || blessed($meta) );

        # Register hooks directly on the alienfile meta to avoid caller()-package
        # issues (Alien::Build's alienfile DSL resolves meta from caller()).
        $meta->register_hook( probe => sub ($b) { $s->alien_probe($b) } );

        # share { ... }
        {
            local $meta->{phase} = 'share';
            $meta->register_hook( download     => sub ($b) { $s->alien_download($b) } );
            $meta->register_hook( extract      => sub ( $b, $src ) { $s->alien_extract( $b, $src ) } );
            $meta->register_hook( build        => sub ($b) { $s->alien_build($b) } );
            $meta->register_hook( gather_share => sub ($b) { $s->alien_gather($b) } );
        }

        # sys { gather ... }
        {
            local $meta->{phase} = 'system';
            $meta->register_hook( gather_system => sub ($b) { $s->alien_gather($b) } );
        }
        return $s;
    }

    sub runtime_prop ($inv) {
        my $s = _self_or_new($inv);
        my $r = $s->_resolve;
        my %p = $s->_proj_opts;
        return {
            version             => $r->version,
            prefix              => $r->prefix,
            install_type        => ( $r->source eq 'sandbox' ? 'share' : 'system' ),
            cflags              => $r->cflags_string(%p),
            cflags_static       => $r->cflags_string( %p, static => true ),
            libs                => $r->libs_string(%p),
            libs_static         => $r->libs_string( %p, static => true ),
            dynamic_libs        => [ $r->ffi_libs ],
            bin_dir             => [ $r->bin_dirs ],
            rpath               => [ rpath($inv) ],
            inline_auto_include => [ $inv->inline_auto_include->@* ],
            alt                 => { map { $_ => true } alt_names($inv) },
            provider            => $r->provider,
            abi_key             => $r->abi_key,
            options             => $r->options
        };
    }

    sub config ( $inv, $key ) {
        my $s  = _self_or_new($inv);
        my $r  = $s->_resolve;
        my $rp = runtime_prop($inv);
        return $rp->{$key} if exists $rp->{$key};
        my $opts = $r->options;
        return $opts->{$key} if exists $opts->{$key};
        return undef;
    }

    sub xs_args ( $inv, %opts ) {
        my $s = _self_or_new($inv);
        return $s->_resolve->xs_args( $s->_proj_opts(%opts) );
    }
    sub mm_args ( $inv, %opts ) { xs_args( $inv, %opts ) }

    sub mb_args ( $inv, %opts ) {
        my $s = _self_or_new($inv);
        return $s->_resolve->mb_args( $s->_proj_opts(%opts) );
    }

    sub activate_env ($inv) {
        my $s = _self_or_new($inv);
        return $s->xeno->activate_env( $s->_resolve );
    }

    # Inline::C / Inline::CPP compatibility (`use Inline C => Config => with => 'Alien::Foo'`)
    sub Inline ( $inv, $lang = 'C' ) {
        my $s   = _self_or_new($inv);
        my $r   = $s->_resolve;
        my $inc = $inv->inline_auto_include;
        my %cfg = ( INC => $r->cflags_string( $s->_proj_opts ), LIBS => $r->libs_string( $s->_proj_opts ) );
        $cfg{AUTO_INCLUDE} = join( "\n", map {"#include <$_>"} @$inc ) if ref($inc) eq 'ARRAY' && @$inc;
        return \%cfg;
    }
};
#
1;
