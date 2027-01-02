package App::Platine;

use strict;
use warnings;
use Platine::Settings;
use Platine::WebServer;

our $VERSION = '0.01';

# $top: top of the repository, if the program runs from there

sub run
{
  my ($class, $top) = @_;
  my $settings = 'Platine::Settings'->new ($top);
  return 'Platine::WebServer'->new ($settings)->run ();
}

1;

__END__

=encoding UTF-8

=head1 NAME

App::Platine - play the music of a machine from the browser of a phone

=head1 SYNOPSIS

  platine --data ~/Music         # then open http://localhost:8282/

=head1 DESCRIPTION

Platine plays the music of one machine, for instance a Raspberry Pi connected to loudspeakers, from the browser of a phone
or of another computer. I<Platine> is the French word for a turntable.

It is a small web server, which controls MPlayer or mpv. The pages show the directories as they are on the disk, without a
database: play a directory or a track, add to the list, random order, previous and next, position, volume, search, web radios.
The same page suits a phone and a laptop, in light and dark colours.

It runs on Linux only, and needs the commands C<mplayer> or C<mpv>, and C<amixer> (package C<alsa-utils>) for the volume.
C<ffmpeg> is optional: it reduces the pictures. On Debian, Ubuntu or Raspberry Pi OS:

  sudo apt install mplayer alsa-utils ffmpeg

=head1 SETTINGS

The settings are in F<~/.config/platine/platine.conf>, in lines such as C<port = 8282>. Each of them is also an option of the command
line, which has priority: C<platine --port 8080>. C<platine --show> prints the settings in use.

=over 4

=item data

Music directory, F<~/Music> by default. Formats: mp3, flac, ogg, oga, wav, wma, m4a, and playlists m3u, m3u8.

=item player

C<mplayer> (default) or C<mpv>, version 0.32 or later. mpv also gives the tags of ogg, wma and m4a files, and the title of the song of a radio.

=item card, mixer

ALSA sound card, C<1> by default, and its volume control, C<PCM> by default. C<aplay -l> lists the cards, and C<amixer -c CARD scontrols>
the controls. Prefer the name of a card to its number, which can change when the machine restarts.

=item ao

Audio output, given to the player as it is: C<pulse>, C<null>... By default, ALSA on C<card>.

=item host, port

Address to listen on, all by default, and port, C<8282> by default.

=item password

Password asked once to each browser; none by default.

=item radio

List of web radios, F<~/.config/platine/radio.txt> by default: in each line, the address, a space, and the name.

=item shutdown

Command which powers off the machine, for instance C</usr/bin/sudo /sbin/shutdown -h now>. It adds the page F</shutdown>, with a button.
None by default.

=item charset

Character set of old names and tags, which are neither UTF-8 nor Latin 1; C<cp1251> by default.

=item cache

Directory of the reduced pictures, F<~/.cache/platine> by default. It can be deleted.

=item fifo

Named pipe or socket between the server and the player, F<platine.fifo> in the directory C<XDG_RUNTIME_DIR> by default.

=item icon

Directory of the icon of the browser tab.

=back

When the program runs from its repository, F<platine.conf>, F<radio.txt>, F<data> and F<platine.fifo> are searched at the top of the repository.

=head1 START WITH THE MACHINE

Write F<~/.config/systemd/user/platine.service>, with the path given by C<which platine>:

  [Unit]
  Description=Web remote control for MPlayer and mpv

  [Service]
  ExecStart=/usr/local/bin/platine
  Restart=on-failure

  [Install]
  WantedBy=default.target

then:

  systemctl --user daemon-reload
  systemctl --user enable --now platine
  sudo loginctl enable-linger $USER        # start without login

A service does not read the settings of the shell. If the modules are found with C<PERL5LIB>, add C<Environment=PERL5LIB=...> to C<[Service]>.

=head1 SECURITY

Platine is made for a home network: do not open its port to Internet. By default, it listens on all the addresses of the machine, without
password, and the connection is not encrypted. Only the files of the music directory can be read, and the pages of other sites cannot press
the buttons.

=head1 COMMANDS FOR SCRIPTS

Every button is a POST request, and the state is given in JSON:

  curl -X POST http://localhost:8282/pause
  curl -X POST "http://localhost:8282/volume?level=40"
  curl http://localhost:8282/state

See F<README.md> for the others.

=head1 SEE ALSO

L<https://github.com/pmarguinaud/platine>, L<mplayer(1)>, L<mpv(1)>

=head1 AUTHOR

Philippe Marguinaud, E<lt>pmarguinaud@hotmail.comE<gt>

=head1 LICENSE

Copyright (C) 2022-2027 Philippe Marguinaud

This program is free software; you can redistribute it and/or modify it under the same terms as Perl itself.

=cut
