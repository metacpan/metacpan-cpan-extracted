use strict;
use warnings;
use Test::More;
use Config;
use File::Temp qw(tempdir);
use POSIX qw(_exit);
use Text::ParseWords qw(shellwords);
use Data::Queue::Shared::Rec;

my $width = 8195;
my $blocks = 12;
my $batch = 2_000;
my $q = Data::Queue::Shared::Rec->new(undef, 2, $width);
is $q->push_multi(chr(0) x $width, chr(1) x $width), 2, 'pre-filled two slots';
pipe(my $done, my $checkpoint) or die $!;
pipe(my $go, my $resume) or die $!;
my $pid = fork // die $!;
unless ($pid) {
    alarm 8;
    close $done;
    close $resume;
    for my $part (1 .. $blocks) {
        for my $i (1 .. $batch) {
            my $seq = 1 + ($part - 1) * $batch + $i;
            _exit(1) unless defined $q->pop && $q->push(chr($seq % 251) x $width);
        }
        syswrite($checkpoint, 'x') == 1 or _exit(2);
        sysread($go, my $signal, 1) == 1 or _exit(3);
    }
    _exit(0);
}
close $go;
close $checkpoint;
my ($samples, $bad) = (0, 0);
for (1 .. $blocks) {
    for (1 .. $batch) {
        my $record = $q->peek;
        next unless defined $record;
        ++$samples;
        ++$bad unless length($record) == $width && $record eq substr($record, 0, 1) x $width;
    }
    last unless sysread($done, my $signal, 1) == 1;
    syswrite($resume, 'x') == 1 or die $!;
}
close $resume;
waitpid $pid, 0;
is $?, 0, 'forked producer and consumer reused the slots';
cmp_ok $samples, '>=', 100, 'peek returned records during concurrent slot reuse';
is $bad, 0, 'concurrent peek returned only intact records';

my $dir = tempdir('rec-peek-XXXXXX', DIR => '.', CLEANUP => 1);
open my $in, '<', 'queue.h' or die $!;
my $header = do { local $/; <$in> };
close $in or die $!;
$header =~ s/(memcpy\(value \+ off, &bits, bytes < sizeof\(bits\) \? bytes : sizeof\(bits\)\);)/$1\n        if (!off) peek_gate();/
    or die 'cannot locate Rec payload copy';
open my $out, '>', "$dir/queue.h" or die $!;
print {$out} $header;
close $out or die $!;
open $out, '>', "$dir/peek.c" or die $!;
print {$out} <<'C';
#include <unistd.h>
#include <stdint.h>
#include <stdio.h>
#include <sys/wait.h>
#undef SIZE_MAX
#define SIZE_MAX UINT32_MAX

static int pause_peek, ready[2], resume[2];
static void peek_gate(void) {
    char c;
    if (pause_peek && (write(ready[1], "x", 1) != 1 || read(resume[0], &c, 1) != 1))
        _exit(1);
}

#include "queue.h"

static int oversized_file(const char *path) {
    char err[QUEUE_ERR_BUFLEN];
    int fd = open(path, O_RDWR|O_CREAT|O_EXCL, 0600);
    if (fd < 0 || ftruncate(fd, (off_t)UINT32_MAX + 1)) return 1;
    if (queue_create(path, 2, QUEUE_MODE_REC, 17, 0600, err) ||
        !strstr(err, "file too large to map")) return 2;
    if (queue_open_fd(fd, QUEUE_MODE_REC, err) ||
        !strstr(err, "file too large to map")) return 3;
    if (queue_open_readonly(path, QUEUE_MODE_REC, err) ||
        !strstr(err, "file too large to map")) return 4;
    QueueGeometry g;
    if (queue_geometry(2, QUEUE_MODE_STR, UINT32_MAX, &g, err)) return 5;
    close(fd);
    return 0;
}

int main(int argc, char **argv) {
    alarm(5);
    if (argc == 2) return oversized_file(argv[1]);
    char err[QUEUE_ERR_BUFLEN];
    QueueHandle *q = queue_create(NULL, 2, QUEUE_MODE_REC, 17, 0600, err);
    if (!q || pipe(ready) || pipe(resume)) return 2;
    if (!queue_rec_try_push(q, "aaaaaaaaaaaaaaaaa")) return 3;

    pid_t child = fork();
    if (child < 0) return 4;
    if (child == 0) {
        alarm(4);
        close(ready[0]); close(resume[1]);
        pause_peek = 1;
        char out[17];
        _exit(queue_rec_peek(q, out) ? 5 : 0);
    }
    close(ready[1]); close(resume[0]);
    char c;
    if (read(ready[0], &c, 1) != 1) return 6;
    if (!queue_rec_try_pop(q, NULL) || !queue_rec_try_push(q, "bbbbbbbbbbbbbbbbb") ||
        !queue_rec_try_push(q, "ccccccccccccccccc")) return 7;
    if (write(resume[1], "x", 1) != 1) return 8;
    int status;
    if (waitpid(child, &status, 0) != child || status) return 9;
    queue_destroy(q);
    return 0;
}
C
close $out or die $!;
my $exe = "$dir/peek";
is system(shellwords($Config{cc}), '-D_GNU_SOURCE', '-D_FILE_OFFSET_BITS=64', '-O2', '-I', $dir,
    '-o', $exe, "$dir/peek.c"), 0, 'peek overlap harness compiled' or BAIL_OUT('compile failed');
SKIP: {
    my $rc = system($exe);
    skip "cannot execute a compiled harness here: $!", 2 if $rc == -1;
    is $rc, 0, 'peek rejects a copy that spans two publications of the same slot';
    is system($exe, "$dir/oversized"), 0, 'queues above a simulated 32-bit SIZE_MAX are refused';
}

done_testing;
