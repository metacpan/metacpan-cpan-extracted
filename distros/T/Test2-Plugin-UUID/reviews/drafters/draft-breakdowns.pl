#!/usr/bin/perl
# Draft reviews/breakdowns/<blob>.json for file contents.
# Subtests are found at any indentation (this project wraps them in do_for_all_dbs).
# Usage: draft-breakdowns.pl OUTDIR REV PATH...   (REV may be a commit; each PATH's blob at REV)
use strict;
use warnings;
use JSON::PP;
use Encode qw/decode/;

my ($outdir, $rev, @paths) = @_ ? @_ : @ARGV;
my $json = JSON::PP->new->pretty->canonical->utf8;

# Runs git with a list of arguments, never through a shell, and returns its output.
sub git_out {
    open(my $fh, '-|', 'git', @_) or die "git: $!";
    local $/;
    my $out = <$fh>;
    close($fh);
    return $? ? undef : $out;
}
my (%stats);

for my $path (@paths) {
    chomp(my $blob = git_out('rev-parse', '--quiet', '--verify', "$rev:$path") // '');
    unless ($blob) { $stats{missing}++; next }
    my $out = "$outdir/$blob.json";
    if (-e $out) { $stats{exists}++; next }

    my @lines = split /\n/, decode('UTF-8', git_out('cat-file', '-p', $blob)), -1;
    pop @lines if @lines && $lines[-1] eq '';

    my $blocks;
    if    ($path =~ /\.md$/)                                    { $blocks = md_blocks(\@lines) }
    elsif ($path =~ /\.(pm|pod|t|pl)$/ || is_perl_script(\@lines)) { $blocks = perl_blocks(\@lines) }

    unless ($blocks && @$blocks) { $stats{none}++; next }

    open my $fh, '>', "$out.tmp" or die "$out.tmp: $!";
    print $fh $json->encode($blocks);
    close $fh;
    rename "$out.tmp", $out or die "rename $out: $!";
    $stats{written}++;
    print "$path $blob " . scalar(@$blocks) . "\n";
}
print STDERR join(' ', map { "$_=$stats{$_}" } sort keys %stats), "\n";

sub is_perl_script { my ($l) = @_; return @$l && $l->[0] =~ m{^#!.*perl} }

sub trim { my $s = shift; $s =~ s/^\s+//; $s =~ s/\s+$//; $s }

sub perl_blocks {
    my ($lines) = @_;
    my $end = @$lines;
    for my $i (0 .. $#$lines) { if ($lines->[$i] =~ /^__(END|DATA)__\s*$/) { $end = $i; last } }

    # Packages, to decide whether names need qualifying.
    my (%pkgs, @pkg_at);
    my $pkg = 'main';
    my $in_pod = 0;
    for my $i (0 .. $end - 1) {
        my $l = $lines->[$i];
        if ($l =~ /^=(\w+)/) { $in_pod = $1 ne 'cut'; $pkg_at[$i] = $pkg; next }
        if (!$in_pod && $l =~ /^\s*package\s+([\w:]+)/) { $pkg = $1; $pkgs{$pkg} = 1 }
        $pkg_at[$i] = $pkg;
    }
    my $qualify = keys(%pkgs) > 1;

    # Subs with bodies.
    my @subs;
    $in_pod = 0;
    for (my $i = 0; $i < $end; $i++) {
        my $l = $lines->[$i];
        if ($l =~ /^=(\w+)/) { $in_pod = $1 ne 'cut'; next }
        next if $in_pod;
        my ($ind, $name, $rest, $subtest);
        if ($l =~ /^(\s*)sub\s+([\w:]+)\b(.*)$/) { ($ind, $name, $rest) = ($1, $2, $3) }
        elsif ($l =~ /^(\s*)subtest\s+(['"]?)(.+?)\2\s*=>/) { ($ind, $name, $rest, $subtest) = ($1, $3, "", 1) }
        else { next }
        next if $rest =~ /^\s*;/;    # forward declaration
        my $last;
        my $depth = braces($l);
        if ($l =~ /\{/ && $depth == 0) { $last = $i }
        else {
            for my $j ($i + 1 .. $end - 1) {
                if ($lines->[$j] =~ /^\Q$ind\E\}/) { $last = $j; last }
            }
        }
        next unless defined $last;
        my $full = ($qualify && !$subtest && $name !~ /::/) ? "$pkg_at[$i]->$name" : $name;
        push @subs, {name => $full, short => ($name =~ /(\w+)$/)[0], lines => [[$i + 1, $last + 1]], first_line => trim($l)};
        $i = $last;
    }

    # POD documentation chunks by method name.
    my %doc;
    $in_pod = 0;
    my @heads;    # [line_index, text]
    for my $i (0 .. $#$lines) {
        my $l = $lines->[$i];
        if ($l =~ /^=(\w+)(.*)$/) {
            my ($cmd, $txt) = ($1, $2);
            $in_pod = $cmd ne 'cut';
            push @heads, [$i, $cmd, trim($txt)];
        }
    }
    for my $h (0 .. $#heads) {
        my ($i, $cmd, $txt) = @{$heads[$h]};
        next unless $cmd eq 'item' || $cmd =~ /^head[234]$/;
        next if $cmd eq 'item' && $txt =~ /^(?:\*|\d+\.)/;    # a bullet or numbered list item names no method
        my $name = doc_name($txt) // next;
        # chunk ends before the next item/head/back/cut that follows some body text
        # A nested =over ... =back (an argument list) belongs to the item.
        my $stop = $#$lines;
        my $seen_body = 0;
        my $depth = 0;
        for my $j ($i + 1 .. $#$lines) {
            my $l = $lines->[$j];
            if ($l =~ /^=over/) { $depth++; $seen_body = 1; next }
            if ($l =~ /^=back/ && $depth) { $depth--; next }
            if ($depth && $l =~ /^=item/) { next }
            if ($l =~ /^=(item|head\d|back|cut)/) {
                if ($seen_body || $l !~ /^=item/) { $stop = $j - 1; last }
                next;
            }
            $seen_body = 1 if $l =~ /\S/;
        }
        $stop-- while $stop > $i && $lines->[$stop] !~ /\S/;
        push @{$doc{$name}}, [$i + 1, $stop + 1];
    }

    my %seen;
    my %used;
    my %code;
    for my $s (@subs) { for my $r (@{$s->{lines}}) { $used{$_} = $code{$_} = 1 for $r->[0] .. $r->[1] } }
    my @blocks;
    for my $s (@subs) {
        my $n = $s->{name};
        $n .= " (" . (++$seen{$n} ) . ")" if $seen{$n}++ && 0;
        my $b = {name => $n, lines => $s->{lines}, first_line => $s->{first_line}};
        if (my $d = $doc{$s->{short}}) {
            # Blocks may share docs (one paragraph documenting several subs);
            # docs never overlap code.
            my @free = grep { my $r = $_; !grep { $code{$_} } $r->[0] .. $r->[1] } @{merge($d)};
            if (@free && !$qualify) {
                $b->{doc_lines} = \@free;
                for my $r (@free) { $used{$_} = 1 for $r->[0] .. $r->[1] }
            }
        }
        push @blocks, $b;
    }

    # Inline POD (a =pod ... =cut stretch beside the code): a =head2 group
    # heading and its intro go with the first item after it, and the wrapper
    # lines (=over, =back, =cut, text between items) with the item before
    # them. =head1 chapter text stays with its chapter.
    {
        my @owned;    # line number -> the block whose docs claim it
        for my $b (@blocks) { for my $r (@{$b->{doc_lines} // []}) { $owned[$_] = $b for $r->[0] .. $r->[1] } }
        my ($in, $start, @segs) = (0, 0);
        for my $i (0 .. $#$lines) {
            my $n = $i + 1;
            if (!$in && $lines->[$i] =~ /^=[a-zA-Z]/) { $in = 1; $start = $n }
            if ($in && $lines->[$i] =~ /^=cut\b/) { push @segs, [$start, $n]; $in = 0 }
        }
        push @segs, [$start, scalar @$lines] if $in;
        for my $s (@segs) {
            my ($from, $to) = @$s;
            my @own = grep { $owned[$_] } $from .. $to;
            next unless @own;
            my %add;
            my $first = $own[0];
            for (my $k = $first - 1; $k >= $from; $k--) {
                my $l = $lines->[$k - 1];
                last if $l =~ /^=head1\b/;
                if ($l =~ /^=head[2-4]\b/) { $add{$_} = $owned[$first] for $k .. $first - 1; last }
            }
            # the stretch's opening =pod/=over and blank lines, before the item or its group heading, go with it too
            my ($lead) = sort { $a <=> $b } grep { $add{$_} } keys %add;
            $lead //= $first;
            if (!grep { $lines->[$_ - 1] !~ /^(?:\s*|=(?:pod|over|encoding)\b.*)$/ } $from .. $lead - 1) {
                $add{$_} = $owned[$first] for $from .. $lead - 1;
            }
            my $cur;
            for my $n ($first .. $to) {
                if ($owned[$n]) { $cur = $owned[$n]; next }
                next if $add{$n};
                my $l = $lines->[$n - 1];
                if ($l =~ /^=head1\b/) { $cur = undef; next }
                if ($l =~ /^=head[2-4]\b/) {
                    my ($next) = grep { $owned[$_] } $n .. $to;
                    my $h1 = $next ? grep({ $lines->[$_ - 1] =~ /^=head1\b/ } $n .. $next) : 1;
                    if ($next && !$h1) { $add{$_} //= $owned[$next] for $n .. $next - 1 }
                    $cur = undef;
                    next;
                }
                $add{$n} = $cur if $cur;
            }
            for my $n (keys %add) { push @{$add{$n}{doc_lines}}, [$n, $n]; $used{$n} = 1 }
        }
        for my $b (@blocks) { $b->{doc_lines} = merge($b->{doc_lines}) if $b->{doc_lines} }

        # Stacked items (=item a, =item b, one body) document several subs: blocks whose docs overlap
        # all get the union, so the page shows the shared docs once, the same for each.
        my @docd = grep { @{$_->{doc_lines} // []} } @blocks;
        my %group = map { $_ => $_ } 0 .. $#docd;
        my $find; $find = sub { my $x = shift; $x = $group{$x} while $group{$x} != $x; $x };
        for my $i (0 .. $#docd) {
            for my $j ($i + 1 .. $#docd) {
                my $hit = grep { my $r = $_; grep { $_->[0] <= $r->[1] && $r->[0] <= $_->[1] } @{$docd[$j]{doc_lines}} } @{$docd[$i]{doc_lines}};
                $group{$find->($j)} = $find->($i) if $hit;
            }
        }
        my %union;
        push @{$union{$find->($_)}}, @{$docd[$_]{doc_lines}} for 0 .. $#docd;
        for my $i (0 .. $#docd) {
            my $u = $union{$find->($i)};
            $docd[$i]{doc_lines} = merge([map { [@$_] } @$u]);
        }
    }

    # Free-standing docs sections: POD lines no sub's docs claim, one block
    # per =head1 chapter (NAME, DESCRIPTION, ...), named for the chapter.
    my (%section, @order);
    my $head;
    $in_pod = 0;
    for my $i (0 .. $#$lines) {
        my $l   = $lines->[$i];
        my $cut = 0;
        if ($l =~ /^=(\w+)(.*)$/) {
            my ($cmd, $txt) = ($1, $2);
            if ($cmd eq 'cut') { $cut = 1 }
            else {
                $in_pod = 1;
                if ($cmd eq 'pod') {
                    # a =pod that opens a new chapter belongs to that chapter
                    my $k = $i + 1;
                    $k++ while $k <= $#$lines && $lines->[$k] !~ /\S/;
                    if ($k <= $#$lines && $lines->[$k] =~ /^=head1\s+(.*)$/) {
                        $head = trim($1);
                        push @order, $head unless $section{$head};
                    }
                }
                if ($cmd eq 'head1') {
                    $head = trim($txt);
                    push @order, $head unless $section{$head};
                }
            }
        }
        if (($in_pod || $cut) && defined($head) && !$used{$i + 1}) {
            push @{$section{$head}}, [$i + 1, $i + 1];
        }
        $in_pod = 0 if $cut;
    }
    my %taken = map { $_->{name} => 1 } @blocks;
    for my $h (@order) {
        my @r = @{merge($section{$h})};
        # trim blank lines at the ends of each range
        for my $r (@r) {
            $r->[0]++ while $r->[0] < $r->[1] && $lines->[$r->[0] - 1] !~ /\S/;
            $r->[1]-- while $r->[1] > $r->[0] && $lines->[$r->[1] - 1] !~ /\S/;
        }
        # drop ranges that hold only POD commands (=cut, =pod, =over, =back)
        @r = grep { my $r = $_; grep { $lines->[$_ - 1] =~ /\S/ && $lines->[$_ - 1] !~ /^=(cut|pod|encoding|over|back)\b/ } $r->[0] .. $r->[1] } @r;
        next unless @r;
        my $name = $taken{$h} ? "$h (docs)" : $h;
        $taken{$name} = 1;
        push @blocks, {name => $name, doc_lines => \@r};
    }
    # Every POD line belongs to a block: what no item or chapter claimed
    # (=pod, =over, =back, =cut, blank lines between items) goes to the
    # chapter it sits in, or the first one after it.
    {
        my %claimed;
        for my $b (@blocks) {
            for my $r (@{$b->{lines} // []}, @{$b->{doc_lines} // []}) { $claimed{$_}++ for $r->[0] .. $r->[1] }
        }
        my @free = sort { $a->{doc_lines}[0][0] <=> $b->{doc_lines}[0][0] } grep { !$_->{lines} } @blocks;
        my $pod = 0;
        for my $i (0 .. $#$lines) {
            my $n = $i + 1;
            $pod = 1 if !$pod && $lines->[$i] =~ /^=[a-zA-Z]/;
            my $here = $pod;
            $pod = 0 if $lines->[$i] =~ /^=cut\b/;
            next if !$here || $claimed{$n};
            my ($home) = (grep({ $_->{doc_lines}[0][0] <= $n } reverse @free), @free);
            unless ($home) {
                $home = {name => 'Documentation', doc_lines => []};
                push @free, $home;
                push @blocks, $home;
            }
            push @{$home->{doc_lines}}, [$n, $n];
        }
        $_->{doc_lines} = merge($_->{doc_lines}) for @free;
    }
    @blocks = sort { first_of($a) <=> first_of($b) } @blocks;

    # unique names
    my %count;
    $count{$_->{name}}++ for @blocks;
    my %n;
    for my $b (@blocks) { $b->{name} .= ' (' . ++$n{$b->{name}} . ')' if $count{$b->{name}} > 1 }
    return \@blocks;
}

sub first_of { my ($b) = @_; ($b->{lines} // $b->{doc_lines})->[0][0] }

sub doc_name {
    my ($t) = @_;
    return $1 if $t =~ /->(\w+)/;
    return $1 if $t =~ /^(\w+)\s*\(/;
    return $1 if $t =~ /^(\w+)\s*$/;
    return $1 if $t =~ /^[\$\@%]\w+\s*=\s*(\w+)\s*\(/;
    return $1 if $t =~ /^(\w+)\s+\S/;    # a DSL keyword form: "schema_sql dialect => $sql", "orm { ... }"; only a sub of that name claims it
    return undef;
}

sub merge {
    my ($r) = @_;
    my @s = sort { $a->[0] <=> $b->[0] } @$r;
    my @out;
    for my $x (@s) {
        if (@out && $x->[0] <= $out[-1][1] + 1) { $out[-1][1] = $x->[1] if $x->[1] > $out[-1][1] }
        else { push @out, [@$x] }
    }
    return \@out;
}

sub braces {
    my ($l) = @_;
    $l =~ s/#.*$//;
    my $o = () = $l =~ /\{/g;
    my $c = () = $l =~ /\}/g;
    return $o - $c;
}

sub md_blocks {
    my ($lines) = @_;
    my @h;
    my $fence = 0;
    for my $i (0 .. $#$lines) {
        my $l = $lines->[$i];
        if ($l =~ /^(```|~~~)/) { $fence = !$fence; next }
        next if $fence;
        push @h, [$i, length($1), trim($2)] if $l =~ /^(#{1,6})\s+(.*)$/;
    }
    return [] unless @h;
    my $ones = grep { $_->[1] == 1 } @h;
    my $level = ($ones <= 1 && grep { $_->[1] == 2 } @h) ? 2 : 1;
    my @top = grep { $_->[1] == $level } @h;
    my @blocks;
    for my $k (0 .. $#top) {
        my $start = $top[$k][0];
        my $stop  = $#$lines;
        for my $x (@h) {
            next unless $x->[0] > $start && $x->[1] <= $level;
            $stop = $x->[0] - 1;
            last;
        }
        $stop-- while $stop > $start && $lines->[$stop] !~ /\S/;
        push @blocks, {name => $top[$k][2], lines => [[$start + 1, $stop + 1]], first_line => trim($lines->[$start])};
    }
    my %count;
    $count{$_->{name}}++ for @blocks;
    my %n;
    for my $b (@blocks) { $b->{name} .= ' (' . ++$n{$b->{name}} . ')' if $count{$b->{name}} > 1 }
    return \@blocks;
}
