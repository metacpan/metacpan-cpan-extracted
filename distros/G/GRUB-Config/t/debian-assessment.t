use v5.38;
use Test2::V0;
use File::Temp qw(tempdir);
use JSON::PP qw(decode_json);

my $dir = tempdir(CLEANUP => 1);
sub write_file ($path, $text) {
    open my $fh, '>', $path or die "$path: $!";
    print {$fh} $text or die "$path: $!";
    close $fh or die "$path: $!";
}
sub assess ($text, $environment = '') {
    write_file("$dir/grub.cfg", $text);
    write_file("$dir/grubenv", "# GRUB Environment Block\n$environment");
    open my $fh, '-|', $^X, 'eg/grub-next-boot', '--json',
        '--config', "$dir/grub.cfg", '--grubenv', "$dir/grubenv",
        '--running-release', '6.12-old' or die "Cannot execute assessment: $!";
    my $output = do { local $/; <$fh> };
    close $fh;
    return (decode_json($output), $? >> 8);
}
my $config = <<'GRUB';
if [ -s $prefix/grubenv ]; then load_env; fi
if [ "${next_entry}" ]; then
  set default="${next_entry}"
  set next_entry=
  save_env next_entry
else
  set default=0
fi
menuentry Old --id old { linux /boot/vmlinuz-6.12-old; initrd /boot/initrd.img-6.12-old; }
menuentry New --id new { linux /boot/vmlinuz-6.12-new root=/dev/example; initrd /boot/initrd.img-6.12-new; }
GRUB
my ($report, $status) = assess($config);
is($status, 0, 'same-release candidate exits zero');
is($report->{kernel_release_comparison}, 'same', 'compares selected release');
is($report->{initrd_comparison}, 'unknown', 'does not infer loaded initrd from its conventional name');
is($report->{running_initrd}, undef, 'running initrd is explicitly unknown');
($report, $status) = assess($config, "next_entry=new\n");
is($status, 1, 'one-shot different-release candidate exits one');
is($report->{selected_menu_path}, ['New'], 'honors one-shot selection via configuration evaluation');
is($report->{candidate_initrds}, ['/boot/initrd.img-6.12-new'], 'records initrd command arguments');
is($report->{candidate_kernel_arguments}, ['root=/dev/example'], 'retains kernel arguments');
open my $fh, '<', "$dir/grubenv" or die $!;
is(do { local $/; <$fh> }, "# GRUB Environment Block\nnext_entry=new\n", 'does not write grubenv');
close $fh or die $!;
($report, $status) = assess("unknown_command\n$config");
is($status, 2, 'unsupported configuration fails closed');
like($report->{error}, qr/unknown command/, 'reports why assessment stopped');

done_testing;
