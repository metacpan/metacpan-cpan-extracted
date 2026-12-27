use v5.40;
use Test2::V0;
use blib;
use Raylib qw[:all];
#
my $camera = {
    position   => { x => 0, y => 0, z =>  0 },
    target     => { x => 0, y => 0, z => -1 },
    up         => { x => 0, y => 1, z =>  0 },
    fovy       => 60,
    projection => CAMERA_PERSPECTIVE()
};
CameraMoveForward( $camera, 2, 0 );
is $camera->{position}{z}, -2, 'CameraMoveForward updates Perl camera hash';
CameraMoveRight( $camera, 1, 0 );
is int( $camera->{position}{x} ), 1, 'CameraMoveRight updates Perl camera hash';
my $forward = GetCameraForward($camera);
is int( $forward->{z} ), -1, 'GetCameraForward';
my $view = GetCameraViewMatrix($camera);
is ref($view), 'HASH', 'GetCameraViewMatrix returns a hash';
my $projection = GetCameraProjectionMatrix( $camera, 16 / 9 );
is ref($projection), 'HASH', 'GetCameraProjectionMatrix returns a hash';
#
done_testing;
