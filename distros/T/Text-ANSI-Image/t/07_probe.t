use strict;
use warnings;
use Test::More;
use Socket;
use MIME::Base64;
use Text::ANSI::Image;

# the replies of a terminal, as they come
my %r = Text::ANSI::Image::probe_replies(
    "\eP>|iTerm2 3.7.10\e\\\e_Gi=31;OK\e\\\e_Gi=32;OK\e\\\e[?62;4;22c");
is_deeply(\%r, { name => 'iTerm2', version => '3.7.10', graphics => 1, file => 1 },
	  'iTerm2: the name, the version, graphics and files');

%r = Text::ANSI::Image::probe_replies("\eP>|kitty(0.39.1)\e\\\e_Gi=31;OK\e\\\e_Gi=32;EBADF:Failed to read image file\e\\\e[?62;c");
is_deeply(\%r, { name => 'kitty', version => '0.39.1', graphics => 1, file => 0 },
	  'kitty on another machine: no files');

%r = Text::ANSI::Image::probe_replies("\eP>|ghostty 1.2.3\e\\\e_Gi=31;OK\e\\\e_Gi=32;OK\e\\\e[?62;22c");
is_deeply([ @r{qw(name version)} ], [ 'ghostty', '1.2.3' ], 'Ghostty');

%r = Text::ANSI::Image::probe_replies("\eP>|ghostty 1.3.2-HEAD-+cb1ef70\e\\\e[?62c");
is($r{version}, '1.3.2-HEAD-+cb1ef70', 'a version of a build');

%r = Text::ANSI::Image::probe_replies("\e[?1;2c");
is_deeply(\%r, { graphics => 0, file => 0 }, 'a terminal which answers DA1 only');

%r = Text::ANSI::Image::probe_replies('');
is_deeply(\%r, {}, 'no reply: nothing known');

# keys typed meanwhile are not taken for the replies
%r = Text::ANSI::Image::probe_replies("x\e_Gi=31;OK\e\\q\e[?62c");
is_deeply(\%r, { graphics => 1, file => 0 }, 'other input is ignored');

# probe: a socket as the terminal, which answers what is asked
sub terminal {
    my $answer = shift;
    socketpair(my $me, my $term, AF_UNIX, SOCK_STREAM, PF_UNSPEC) or die "socketpair: $!";
    my $pid = fork // die "fork: $!";
    if ($pid == 0) {
	close $me;
	our $term_out = $term;
	my $in = '';
	while (sysread $term, my $buf, 4096) {
	    $in .= $buf;
	    last if $in =~ /\e\[c\z/;
	}
	syswrite $term, $answer->($in) if $answer;
	sleep 3 unless $answer;
	exit 0;
    }
    close $term;
    ($me, $pid);
}

my $asked;
my($fh, $pid) = terminal(sub {
    $asked = shift;
    my($path) = $asked =~ /i=32,[^;]*;([^\e]*)/;
    $path = decode_base64($path);
    # iTerm2 reads only a PNG by its path
    my $file = do { open my $fh, '<:raw', $path and local $/; <$fh> // '' } =~ /\A\x89PNG\r\n\x1a\n.*IEND.{4}\z/s
	? 'OK' : 'EBADF:Failed to read image file';
    "\eP>|iTerm2 3.7.10\e\\\e_Gi=31;OK\e\\\e_Gi=32;$file\e\\\e[?62;c";
});
my $probe = Text::ANSI::Image->probe(fh => $fh);
waitpid $pid, 0;
is_deeply($probe, { name => 'iTerm2', version => '3.7.10', graphics => 1, file => 1 },
	  'probe: the replies of the terminal');

# what is asked, in a terminal of its own
($fh, $pid) = terminal(sub {
    my $in = shift;
    $in =~ /\A\e\[>0q\e_Gi=31,s=1,v=1,a=q,t=d,f=24;AAAA\e\\\e_Gi=32,s=1,v=1,a=q,t=f,f=100;[A-Za-z0-9+\/=]+\e\\\e\[c\z/
	? "\e[?62c" : "\e_Gi=31;OK\e\\\e[?62c";
});
is_deeply(Text::ANSI::Image->probe(fh => $fh), { graphics => 0, file => 0 }, 'probe: what is sent');
waitpid $pid, 0;

# no reply: nothing, after the timeout
($fh, $pid) = terminal(undef);
my $t = time;
is(Text::ANSI::Image->probe(fh => $fh, timeout => 1), undef, 'probe: no reply');
cmp_ok(time - $t, '<=', 2, 'probe: not longer than the timeout');
kill 'TERM', $pid; waitpid $pid, 0;

# replies which come in parts, the second after the clock passes a
# second: the time left is counted finer than in seconds
{
    require Time::HiRes;
    ($fh, $pid) = terminal(sub {
	select undef, undef, undef, 0.2;
	syswrite $main::term_out, "\eP>|iTerm2 3.7.10\e\\";
	select undef, undef, undef, 0.1;
	"\e_Gi=31;OK\e\\\e[?62c";
    });
    my $now = Time::HiRes::time();
    my $wait = 1 - ($now - int $now) - 0.1;
    Time::HiRes::sleep($wait < 0 ? $wait + 1 : $wait);
    my $r = Text::ANSI::Image->probe(fh => $fh);
    waitpid $pid, 0;
    is($r && $r->{name}, 'iTerm2', 'probe: replies in parts across a second');
}

# the file is removed
($fh, $pid) = terminal(sub {
    # the path comes back as the name
    my($path) = shift =~ /i=32,[^;]*;([^\e]*)/;
    "\eP>|$path 1\e\\\e[?62c";
});
$asked = decode_base64(Text::ANSI::Image->probe(fh => $fh)->{name} // '');
waitpid $pid, 0;
ok($asked && !-e $asked, 'probe: the file asked of is removed');

# no terminal
is(Text::ANSI::Image->probe(tty => '/nonexistent/tty'), undef, 'probe: no terminal');

done_testing;
