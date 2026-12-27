use v5.40;
use File::Copy qw(move);
use File::Path qw(make_path);
use File::Spec ();
use Xeno::Recipe;
#
name 'ninja';
kind 'binary';
description 'Small build system with a focus on speed';
homepage 'https://ninja-build.org';
license 'Apache-2.0';
driver 'archive';
#
add_version '1.12.1' => [
    sub ($ctx) {
        if ( $ctx->is_windows ) {
            return {
                url              => 'https://github.com/ninja-build/ninja/releases/download/v1.12.1/ninja-win.zip',
                sha256           => 'f550fec705b6d6ff58f2db3c374c2277a37691678d6aba463adcbb129108467a',
                strip_components => 0
                }
                if $ctx->arch eq 'x64';
            return {
                url              => 'https://github.com/ninja-build/ninja/releases/download/v1.12.1/ninja-winarm64.zip',
                sha256           => '79c96a50e0deafec212cfa85aa57c6b74003f52d9d1673ddcd1eab1c958c5900',
                strip_components => 0
                }
                if $ctx->arch eq 'a64';
        }
        elsif ( $ctx->is_linux && $ctx->arch eq 'x64' ) {
            return {
                url              => 'https://github.com/ninja-build/ninja/releases/download/v1.12.1/ninja-linux.zip',
                sha256           => '6f98805688d19672bd699fbbfa2c2cf0fc054ac3df1f0e6a47664d963d530255',
                strip_components => 0
            };
        }
        elsif ( $ctx->is_darwin ) {
            return {
                url              => 'https://github.com/ninja-build/ninja/releases/download/v1.12.1/ninja-mac.zip',
                sha256           => '89a287444b5b3e98f88a945afa50ce937b8ffd1dcc59c555ad9b1baf855298c9',
                strip_components => 0
            };
        }
        return undef;
    },
    {   url              => 'https://github.com/ninja-build/ninja/archive/v1.12.1.tar.gz',
        sha256           => '821bdff48a3f683bc4bb3b6f0b5fe7b2d647cf65d52aeb63328c91a6c6df285a',
        strip_components => 1,
        driver           => 'cmake'
    }
];
#
add_tool_deps 'cmake@>=3.15', when => sub ($ctx) {
    ( $ctx->source->{driver} // 'archive' ) eq 'cmake';
};
#
on_install sub ($ctx) {
    if ( ( $ctx->driver // 'archive' ) eq 'cmake' ) {
        $ctx->run_driver('cmake');
        return;
    }
    my $exe      = $ctx->is_windows ? 'ninja.exe' : 'ninja';
    my $root_exe = File::Spec->catfile( $ctx->src_dir, $exe );
    my $bin_dir  = File::Spec->catdir( $ctx->stage_dir, 'bin' );
    my $bin_exe  = File::Spec->catfile( $bin_dir, $exe );
    if ( -f $root_exe && !-f $bin_exe ) {
        make_path($bin_dir) unless -d $bin_dir;
        move( $root_exe, $bin_exe ) or die "Failed to move '$root_exe' to '$bin_exe': $!\n";
    }
    die "Expected ninja executable at '$bin_exe'\n" unless -f $bin_exe;
    chmod 0755, $bin_exe if !$ctx->is_windows;
};
#
on_test sub ($ctx) {
    my $exe = File::Spec->catfile( $ctx->stage_dir, 'bin', ( $ctx->is_windows ? 'ninja.exe' : 'ninja' ) );
    die "Expected ninja binary at '$exe'\n" unless -f $exe;
    $ctx->run( $exe, '--version' )          unless $ctx->is_cross;
};
