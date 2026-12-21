use v5.34;
use warnings;
use feature qw(signatures isa);
no warnings qw(experimental::signatures experimental::isa);

use Test::More;

# IO's diagnostics normally come from the main Nama package. Loading just
# IO keeps these routing checks independent of the UI and audio engines.
BEGIN {
    package Audio::Nama;
    use Data::Dumper::Concise;
    use Audio::Nama::Globals qw(:all);
    use Audio::Nama::JackNative qw(:all);
    use Audio::Nama::Jack;
    sub logpkg { }
    sub throw { die join q(), @_ }
}
use Audio::Nama::IO;

for my $case (
    [1, 0, 'jack_multi_in', 'jack_multi_out', 'system', 'system'],
    [0, 1, 'soundcard_device_in', 'soundcard_device_out', 'capture-device', 'playback-device'],
) {
    my ($fake_jack, $fake_alsa, @expected) = @$case;
    $Audio::Nama::config = {
        opts => { J => $fake_jack, A => $fake_alsa },
        alsa_capture_device => 'capture-device',
        alsa_playback_device => 'playback-device',
    };
    is_deeply([
        Audio::Nama::IO::soundcard_input_type_string(), Audio::Nama::IO::soundcard_output_type_string(),
        Audio::Nama::IO::soundcard_input_device_string(), Audio::Nama::IO::soundcard_output_device_string(),
    ], \@expected, "soundcard routing follows fake JACK=$fake_jack, ALSA=$fake_alsa");
}

for my $case (
    [1, 5, '-chorder:5'],
    [2, 7, '-chorder:7,8'],
    [4, 5, '-chorder:5,6,7,8'],
    [2, 2, '-chorder:2,3'],
    [2, 1, ''],
    [1, undef, ''],
) {
    my ($channels, $first, $expected) = @$case;
    my $io = Audio::Nama::IO::from_alsa_soundcard_device->new(
        source_channels => $channels, source_id => $first,
    );
    is($io->rec_route, $expected,
        'select input channels: count ' . $channels . ', first ' . ($first // 'default'));
}

for my $case (
    [1, 5, ' -chorder:0,0,0,0,1'],
    [2, 5, ' -chorder:0,0,0,0,1,2'],
    [2, 2, ' -chorder:0,1,2'],
    [4, 3, ' -chorder:0,0,1,2,3,4'],
    [2, 1, ''],
    [2, undef, ''],
) {
    my ($channels, $first, $expected) = @$case;
    my $io = Audio::Nama::IO::to_alsa_soundcard_device->new(
        output_channels => $channels, send_id => $first,
    );
    is($io->ecs_extra, $expected,
        'place output channels: count ' . $channels . ', first ' . ($first // 'default'));
}

done_testing;