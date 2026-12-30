package Text::ANSI::Image::kitty;

# The Unicode placeholders of the kitty graphics protocol (kitty,
# Ghostty, iTerm2 3.7.3 and later).  An image is shown by two things:
#
#   - rows of the placeholder character U+10EEEE in the text, one for
#     a cell, with the number of the row and the column as combining
#     characters and the id of the image as the foreground color;
#   - its data, sent once to the terminal itself by flush, as an APC
#     sequence which makes a "virtual placement" of the image (U=1);
#     or, with inline, put in the rows, so that it is sent again
#     whenever they are shown.
#
# The rows are plain text with a color, so they are laid out as any
# text; less shows them with LESSUTFCHARDEF=10EEEE:p.

use v5.16;
use warnings;
use parent 'Text::ANSI::Image';
use MIME::Base64 qw(encode_base64);
use Compress::Zlib qw(compress crc32);
use File::Temp ();
use POSIX qw(ceil);
use List::Util qw(max);
use File::Spec;
use Digest::MD5 qw(md5_hex);

# The combining characters for the row and column numbers, from 0, as
# the kitty protocol defines them: those of UnicodeData.txt 6.0.0 with
# "Mn;230;NSM;;" (above the base, no decomposition), but 0300-0304,
# 0306-030C, 030F, 0311, 0313, 0314, 0342, 0653 and 0654, which may be
# fused with the base by normalization.  Written out, so that a perl
# with other Unicode data gives the same numbers.
my @DIACRITICS = map { chr hex } qw(
    0305 030D 030E 0310 0312 033D 033E 033F 0346 034A 034B 034C
    0350 0351 0352 0357 035B 0363 0364 0365 0366 0367 0368 0369
    036A 036B 036C 036D 036E 036F 0483 0484 0485 0486 0487 0592
    0593 0594 0595 0597 0598 0599 059C 059D 059E 059F 05A0 05A1
    05A8 05A9 05AB 05AC 05AF 05C4 0610 0611 0612 0613 0614 0615
    0616 0617 0657 0658 0659 065A 065B 065D 065E 06D6 06D7 06D8
    06D9 06DA 06DB 06DC 06DF 06E0 06E1 06E2 06E4 06E7 06E8 06EB
    06EC 0730 0732 0733 0735 0736 073A 073D 073F 0740 0741 0743
    0745 0747 0749 074A 07EB 07EC 07ED 07EE 07EF 07F0 07F1 07F3
    0816 0817 0818 0819 081B 081C 081D 081E 081F 0820 0821 0822
    0823 0825 0826 0827 0829 082A 082B 082C 082D 0951 0953 0954
    0F82 0F83 0F86 0F87 135D 135E 135F 17DD 193A 1A17 1A75 1A76
    1A77 1A78 1A79 1A7A 1A7B 1A7C 1B6B 1B6D 1B6E 1B6F 1B70 1B71
    1B72 1B73 1CD0 1CD1 1CD2 1CDA 1CDB 1CE0 1DC0 1DC1 1DC3 1DC4
    1DC5 1DC6 1DC7 1DC8 1DC9 1DCB 1DCC 1DD1 1DD2 1DD3 1DD4 1DD5
    1DD6 1DD7 1DD8 1DD9 1DDA 1DDB 1DDC 1DDD 1DDE 1DDF 1DE0 1DE1
    1DE2 1DE3 1DE4 1DE5 1DE6 1DFE 20D0 20D1 20D4 20D5 20D6 20D7
    20DB 20DC 20E1 20E7 20E9 20F0 2CEF 2CF0 2CF1 2DE0 2DE1 2DE2
    2DE3 2DE4 2DE5 2DE6 2DE7 2DE8 2DE9 2DEA 2DEB 2DEC 2DED 2DEE
    2DEF 2DF0 2DF1 2DF2 2DF3 2DF4 2DF5 2DF6 2DF7 2DF8 2DF9 2DFA
    2DFB 2DFC 2DFD 2DFE 2DFF A66F A67C A67D A6F0 A6F1 A8E0 A8E1
    A8E2 A8E3 A8E4 A8E5 A8E6 A8E7 A8E8 A8E9 A8EA A8EB A8EC A8ED
    A8EE A8EF A8F0 A8F1 AAB0 AAB2 AAB3 AAB7 AAB8 AABE AABF AAC1
    FE20 FE21 FE22 FE23 FE24 FE25 FE26 10A0F 10A38 1D185 1D186 1D187
    1D188 1D189 1D1AA 1D1AB 1D1AC 1D1AD 1D242 1D243 1D244
);

my $PLACEHOLDER = "\x{10EEEE}";

# The terminals: kitty (which sets no TERM_PROGRAM), Ghostty (cmux is
# one too), and iTerm2 3.7.3 or later.  TERM_PROGRAM is inherited by a
# terminal started from another, so it can be wrong.
sub supported {
    my $prog = $ENV{TERM_PROGRAM} // '';
    return version_ge($ENV{TERM_PROGRAM_VERSION} // '', '3.7.3') if $prog eq 'iTerm.app';
    return 1 if $prog eq 'ghostty';
    ($ENV{TERM} // '') eq 'xterm-kitty';
}

# The numbers of a version as far as they go: 3.6.0beta2 is 3.6.0
sub version_ge {
    my($v, $min) = @_;
    my @a = ($v =~ /\A([\d.]*)/)[0] =~ /(\d+)/g or return 0;
    my @b = split /\./, $min;
    for my $i (0 .. $#b) {
	my $x = $a[$i] // 0;
	return 1 if $x > $b[$i];
	return 0 if $x < $b[$i];
    }
    1;
}

# A row or a column is a combining character
sub max_cells { scalar @DIACRITICS }

my $serial = 0;

# The sequences in a string which send images, for tmux to pass them
# to the terminal outside: in a DCS, with their ESCs doubled.  Those
# next to each other go in one DCS, up to $DCS bytes (tmux drops one of
# more than 1 MB): tmux sets the modes of the mouse again before each,
# for which iTerm2 waits 1/20 second.
my $DCS = 500_000;

sub pass {
    my($self, $s) = @_;
    $self->{tmux} or return $s;
    $s =~ s{((?:\e_G[^\e]*+\e\\)++)}{
	my @dcs = ('');
	for my $apc ($1 =~ /\e_G[^\e]*+\e\\/g) {
	    push @dcs, '' if length($dcs[-1]) + length($apc) > $DCS;
	    $dcs[-1] .= $apc =~ s/\e/\e\e/gr;
	}
	join '', map { "\ePtmux;$_\e\\" } @dcs;
    }ger;
}

sub render {
    my($self, $file, $w, $h, $type, $cols, $rows) = @_;
    # not reduced below twice the pixels of the cells, on the screen
    # (which the tty tells) or of the image, so that it is drawn finely
    my $cw = ($self->terminal)[2] || $Text::ANSI::Image::CELL[0];
    my($sw) = $self->screen_cell;
    $cw = $sw if $sw and $sw > $cw;
    my $inline = $self->{inline} // '';
    # rows: the pixels of the cells, no more, as they are sent on every
    # row whenever it is shown
    return map { $self->pass($_) } $self->render_rows($file, $w, $type, $cols, $rows, $cols * $cw)
	if $inline eq 'rows';
    # file: the PNG itself, which the terminal reduces, by its path, or
    # one made of another type, kept in cache
    # data: the pixels of the cells, no more, as all of it is sent again
    # whenever it is shown
    # so with tmux => 'file', where flush sends the path
    my $file_ok = $inline eq 'file' || !$inline && ($self->{tmux} // '') eq 'file';
    my $by_path = $file_ok && ($type eq 'png' || $self->{cache});
    my $max = $cols * $cw * ($inline eq 'data' ? 1 : 2);
    my $png = $by_path && $type eq 'png' ? $file
	    : $by_path ? $self->cached_png($file, $w, $type, $max)
	    : $self->png($file, $w, $type, $max);
    defined $png or return;
    my $id = new_id();
    my $send = '';
    if ($by_path) {
	my $path = path64($png);
	$send = "\e_Ga=T,U=1,i=$id,f=100,t=f,q=2,c=$cols,r=$rows;$path\e\\";
	if (!$inline) {
	    push @{$self->{_queue}}, [ $id, $cols, $rows, $png, $send ];
	    $send = '';
	}
    } elsif ($inline) {
	$send = apc("a=T,U=1,i=$id,f=100,q=2,c=$cols,r=$rows", Text::ANSI::Image::slurp($png) // return);
    } else {
	push @{$self->{_queue}}, [ $id, $cols, $rows, $png ];
    }
    $send = $self->pass($send);
    my $osc = $self->{osc} ? osc($id, $cols, $rows, $file) : '';
    map {
	($_ == 0 ? $send : '') . $osc . placeholders($id, $_, $cols);
    } 0 .. $rows - 1;
}

# rows: each row is an image of its own, of the pixels of a slice of
# the image, sent at the beginning of the row, so that a row shows its
# slice whenever it is shown, without the others.  The terminal fits an
# image in its cells keeping its shape, so that every slice has the
# shape of a row of the cells, of the screen or as taken for the
# layout: M lines of TW pixels, the image padded with transparent
# pixels to the right and the bottom.
sub render_rows {
    my($self, $file, $w, $type, $cols, $rows, $max) = @_;
    my($cw, $chh) = $self->screen_cell;
    ($cw, $chh) = ($self->terminal)[2, 3] unless $cw;
    ($cw, $chh) = @Text::ANSI::Image::CELL unless $cw && $chh;
    # with cache, a PNG for each slice, named by the image and the cells
    my @path;
    if ($self->{cache}) {
	my $key = $self->cache_key($file, rows => $cols, $rows, $cw, $chh, $max) // return;
	@path = map { File::Spec->catfile($self->{cache}, "$key-$_.png") } 0 .. $rows - 1;
	return map { by_path($path[$_], $cols) } 0 .. $rows - 1
	    unless grep { not -s } @path;
    }
    my($pw, $ph, $data, $ch) = @{ $self->pixels($file, $max) // return };
    my $up = sub { ceil($_[0] - 1e-9) };
    my $m = max($up->($pw * $chh / ($cols * $cw)), $up->($ph / $rows), 1);
    my $tw = max($up->($m * $cols * $cw / $chh), $pw);
    my $pad = ($tw > $pw || $m * $rows > $ph) && $ch == 3;
    my $clear = "\0" x (4 * $tw);
    map {
	my $r = $_;
	my $slice = join '', map {
	    my $y = $r * $m + $_;
	    if ($y >= $ph) {
		$clear;
	    } else {
		my $line = substr $data, $y * $pw * $ch, $pw * $ch;
		$line = join '', map { "$_\xff" } unpack '(a3)*', $line if $pad;
		$line . substr $clear, 0, 4 * ($tw - $pw);
	    }
	} 0 .. $m - 1;
	my $pix = Text::ANSI::Image::opaque([ $tw, $m, $slice, $pad ? 4 : $ch ]);
	# the data itself, when the slice can not be kept in cache
	if (@path and write_file($path[$r], png_data(@$pix))) {
	    by_path($path[$r], $cols);
	} else {
	    my $id = new_id(1);
	    my $keys = sprintf 'a=T,U=1,i=%d,f=%d,o=z,s=%d,v=%d,q=2,c=%d,r=1', $id, $pix->[3] * 8, $tw, $m, $cols;
	    apc($keys, compress($pix->[2])) . placeholders($id, 0, $cols);
	}
    } 0 .. $rows - 1;
}

# A row of a slice in the PNG of PATH, which the terminal reads
sub by_path {
    my($path, $cols) = @_;
    my $id = new_id(1);
    my $b64 = path64($path);
    "\e_Ga=T,U=1,i=$id,f=100,t=f,q=2,c=$cols,r=1;$b64\e\\" . placeholders($id, 0, $cols);
}

# A path as bytes, UTF-8 when it is a string of characters, as a path
# given decoded is, and in base64 as the terminal takes it
sub bytes_of {
    my $s = shift;
    utf8::encode($s) if utf8::is_utf8($s);
    $s;
}
sub path64 { encode_base64(bytes_of(File::Spec->rel2abs(shift)), '') }

# The name of the files made of FILE in cache, for the KEYS: of the
# path, the size and the time of the file and the keys, so that
# another image or another size is another name.  undef when the file
# is not there.
sub cache_key {
    my($self, $file, @keys) = @_;
    my @st = stat $file or return undef;
    md5_hex(join "\0", bytes_of(File::Spec->rel2abs($file)), @st[7, 9], @keys);
}

# A PNG of FILE, of another type, not wider than MAX, kept in cache
sub cached_png {
    my($self, $file, $w, $type, $max) = @_;
    my $key = $self->cache_key($file, png => $max) // return undef;
    my $path = File::Spec->catfile($self->{cache}, "$key.png");
    return $path if -s $path;
    my $png = $self->png($file, $w, $type, $max) // return undef;
    my $data = Text::ANSI::Image::slurp($png) // return undef;
    write_file($path, $data) ? $path : undef;
}

# Write DATA to PATH by a file renamed to it, so that a program which
# reads it at the same time never sees a part of it
sub write_file {
    my($path, $data) = @_;
    my($vol, $dir) = File::Spec->splitpath($path);
    my $tmp = eval { File::Temp->new(DIR => File::Spec->catpath($vol, $dir, ''), UNLINK => 0) } or return;
    binmode $tmp;
    print $tmp $data and close $tmp or do { unlink $tmp->filename; return };
    rename $tmp->filename, $path or do { unlink $tmp->filename; return };
    1;
}

# A PNG of W x H pixels of CH bytes, RGB (3) or RGBA (4), of 8 bits,
# with no filter
sub png_data {
    my($w, $h, $data, $ch) = @_;
    my $chunk = sub {
	my($type, $body) = @_;
	pack('N', length $body) . $type . $body . pack('N', crc32($type . $body));
    };
    my $n = $w * $ch;
    "\x89PNG\r\n\x1a\n"
	. $chunk->(IHDR => pack 'NNCCCCC', $w, $h, 8, $ch == 4 ? 6 : 2, 0, 0, 0)
	. $chunk->(IDAT => compress(join '', map { "\0" . substr $data, $_ * $n, $n } 0 .. $h - 1))
	. $chunk->(IEND => '');
}

# An id of 24 bits that another program is not likely to use: of the
# process and of a serial number; for rows, which takes many, of fewer
# bits of the process and more of the serial number
sub new_id {
    my $many = shift;
    ++$serial;
    return 0x800000 | (($$ & 0x7f) << 16) | ($serial & 0xffff) if $many;
    ((($$ & 0xffff) << 8) | ($serial & 0xff)) | 0x010000;
}

# The cells of the row R of the image ID, in its color
sub placeholders {
    my($id, $r, $cols) = @_;
    sprintf("\e[38;2;%d;%d;%dm", ($id >> 16) & 255, ($id >> 8) & 255, $id & 255)
	. join('', map { $PLACEHOLDER . $DIACRITICS[$r] . $DIACRITICS[$_] } 0 .. $cols - 1)
	. "\e[39m";
}

# The APC which sends DATA with KEYS, in chunks of 4096 bytes of base64
sub apc {
    my($keys, $data) = @_;
    my @chunk = unpack '(A4096)*', encode_base64($data, '');
    join '', map {
	my $more = $_ < $#chunk ? 1 : 0;
	"\e_G" . ($_ == 0 ? "$keys,m=$more" : "q=2,m=$more") . ";$chunk[$_]\e\\";
    } 0 .. $#chunk;
}

# A private OSC, which terminals ignore, with the id, the size in cells
# and the file of an image, for a program which draws the image itself
# where its cells are, as ansi2pdf.  On every row, so that a part of
# the rows still has it.  None for a file name with a control
# character, which would end the sequence.
my $OSC = 7771;
sub osc {
    my($id, $cols, $rows, $file) = @_;
    my $path = File::Spec->rel2abs($file);
    return '' if $path =~ /[\x00-\x1f\x7f]/;
    "\e]$OSC;i=$id,c=$cols,r=$rows;$path\e\\";
}

# Send the images to the terminal, in chunks of 4096 bytes of base64,
# and forget them.  With resend, the sequences which send them again
# by the path of each file, of the file itself (t=f) or of a PNG made
# from it (t=t), which is kept for the terminal to read and remove,
# are appended to that file.
sub flush {
    my $self = shift;
    my @q = @{delete $self->{_queue} // []} or do {
	# the images in the rows (inline) need no file made by png
	$self->temp_done;
	return;
    };
    if (open my $tty, '>>:raw', $self->{tty}) {
	my $all = '';		# for tmux: all of them together (pass)
	for my $q (@q) {
	    my($id, $cols, $rows, $png, $send) = @$q;
	    if (defined $send) {
		$all .= $send;
		next;
	    }
	    my $data = Text::ANSI::Image::slurp($png) // next;
	    $data = apc("a=T,U=1,i=$id,f=100,q=2,c=$cols,r=$rows", $data);
	    if ($self->{tmux}) { $all .= $data } else { print $tty $data }
	}
	print $tty $self->pass($all);
	close $tty;
    }
    if (defined $self->{resend} and open my $re, '>>:raw', $self->{resend}) {
	my %temp = map { ("$_" => $_) } @{$self->{_temp} // []};
	for my $q (@q) {
	    my($id, $cols, $rows, $png) = @$q;
	    my $t = 'f';
	    if (my $tmp = $temp{$png}) {
		$tmp->unlink_on_destroy(0);
		$t = 't';
	    }
	    my $path = path64($png);
	    print $re $self->pass("\e_Ga=T,U=1,i=$id,f=100,t=$t,q=2,c=$cols,r=$rows;$path\e\\");
	}
	close $re;
    }
    $self->temp_done;
}

1;

__END__

=encoding utf-8

=head1 NAME

Text::ANSI::Image::kitty - images by the Unicode placeholders of the kitty graphics protocol

=head1 SYNOPSIS

    use Text::ANSI::Image;
    my $img = Text::ANSI::Image->new(method => 'kitty');

=head1 DESCRIPTION

The method C<kitty> of L<Text::ANSI::Image>.  Each cell of an image is
the placeholder character U+10EEEE, with its row and column as
combining characters and the id of the image as the 24-bit foreground
color.  B<flush> sends the images to the terminal, which draws each
in the cells of its id; with B<inline>, the rows have them.

The terminal is supported when C<TERM_PROGRAM> is C<ghostty>, or
C<iTerm.app> with C<TERM_PROGRAM_VERSION> 3.7.3 or later, or when
C<TERM> is C<xterm-kitty>.  A terminal started from another may
inherit its C<TERM_PROGRAM>, which is then wrong.

herdr (0.8.0), a multiplexer of terminals, supports the protocol when
C<kitty_graphics = true> is in C<[experimental]> of its configuration,
but does not read the files of the images (C<t=f>, C<t=t>).  It leaves
C<TERM_PROGRAM> as it is: herdr started from iTerm2 is taken for
iTerm2, whether its C<kitty_graphics> is on or not.

With B<inline> of L<Text::ANSI::Image>, the rows have the sequences
which send the images, so that a pager sends them again whenever it
shows the rows.

An image is at most 297 columns wide and 297 rows high, the number of
the combining characters.  A pager has to take U+10EEEE as a printable
character: C<less> 632 or later does with C<LESSUTFCHARDEF=10EEEE:p>,
and with C<-R> for the colors.  Ghostty, iTerm2 3.7.10 or later and
herdr keep an image on the screen it is sent to: a pager which goes to
the alternate screen after the images are sent, as C<less> without
C<-X>, does not show them there.
The cells that a search of C<less> highlights are drawn in its color
instead of the image.

=head1 SEE ALSO

L<Text::ANSI::Image>,
L<Terminal graphics protocol, Unicode placeholders|https://sw.kovidgoyal.net/kitty/graphics-protocol/#unicode-placeholders>

=head1 LICENSE

Copyright © 2026 Kazumasa Utashiro.

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.

=cut
