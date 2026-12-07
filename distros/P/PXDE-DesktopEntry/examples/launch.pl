use v5.36;
use Linux::Event::Loop;
use PXDE::DesktopEntry;
my $file = shift // die "Usage: perl examples/launch.pl /path/app.desktop [local-files...]\n";
my $entry = PXDE::DesktopEntry->new(file => $file);
die join("\n", $entry->errors) unless $entry->valid;
my $loop = Linux::Event::Loop->new;
$entry->launch(loop => $loop, files => \@ARGV,
    on_exit => sub ($process) {
        say 'Exit status: ' . ($process->exit_code // ('signal ' . $process->term_signal));
        $loop->stop;
    });
$loop->run;
