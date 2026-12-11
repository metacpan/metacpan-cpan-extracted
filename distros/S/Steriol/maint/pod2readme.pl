#!/usr/bin/env perl
# README.md from the POD of lib/Steriol.pm, with core modules only.
#   perl maint/pod2readme.pl            writes README.md
#   perl maint/pod2readme.pl --check    exits 1 when README.md is stale
use v5.36;

package Steriol::Maint::Pod2Markdown {
    use parent -norequire, 'Pod::Simple';
    require Pod::Simple;

    sub new ($class) {
        my $self = Pod::Simple::new($class);
        $self->{md} = { out => '', stack => [], buf => [] };
        $self->accept_targets('markdown');
        $self->nbsp_for_S(1);
        return $self;
    }

    sub _md ($self) { $self->{md} }

    sub _esc ($t) { $t =~ s/([\\`*_\[\]<>])/\\$1/gr }

    sub _push ($self) { push @{ $self->_md->{buf} }, '' }
    sub _pop ($self)  { pop @{ $self->_md->{buf} } }
    sub _add ($self, $t) {
        my $b = $self->_md->{buf};
        if (@$b) { $b->[-1] .= $t } else { $self->_md->{out} .= $t }
    }

    sub _handle_element_start ($self, $el, $attr) {
        my $md = $self->_md;
        push @{ $md->{stack} }, [ $el, $attr ];
        if ($el =~ /\A(?:head[1-4]|Para|Verbatim|item-\w+|C|B|I|F|L|X)\z/) { $self->_push }
        if ($el =~ /\Aover-/) { $md->{depth}++ }
        return;
    }

    sub _handle_text ($self, $text) {
        my $md = $self->_md;
        my $in = join ' ', map { $_->[0] } @{ $md->{stack} };
        if ($in =~ /\b(?:Verbatim|C)\b/) { $self->_add($text) }
        else { $self->_add(_esc($text)) }
        return;
    }

    sub _handle_element_end ($self, $el, @) {
        my $md   = $self->_md;
        my ($e, $attr) = @{ pop @{ $md->{stack} } };
        my $ind  = q(  ) x (($md->{depth} || 1) - 1);
        if ($el =~ /\Ahead([1-4])\z/) { my $t = $self->_pop; $md->{out} .= ('#' x $1) . " $t\n\n" }
        elsif ($el eq 'Para') {
            my $t = $self->_pop;
            $md->{out} .= ($md->{depth} ? '  ' x $md->{depth} : '') . "$t\n\n";
        }
        elsif ($el eq 'Verbatim') {
            my $t = $self->_pop;
            my @l = split /\n/, $t;
            my ($min) = sort { $a <=> $b } map { /\A( *)\S/ ? length $1 : () } @l;
            $min //= 0;
            s/\A {$min}// for @l;
            $md->{out} .= "```perl\n" . join("\n", @l) . "\n```\n\n";
        }
        elsif ($el eq 'item-bullet') { my $t = $self->_pop; $md->{out} .= "$ind- $t\n\n" }
        elsif ($el eq 'item-number') { my $t = $self->_pop; $md->{out} .= "${ind}1. $t\n\n" }
        elsif ($el eq 'item-text')   { my $t = $self->_pop; $md->{out} .= "$ind- **$t**\n\n" }
        elsif ($el =~ /\Aover-/) { $md->{depth}-- }
        elsif ($el eq 'C') { my $t = $self->_pop; my $f = $t =~ /`/ ? '`` ' : '`'; $self->_add($f . $t . ($f eq '`' ? '`' : ' ``')) }
        elsif ($el eq 'B') { $self->_add('**' . $self->_pop . '**') }
        elsif ($el eq 'I' || $el eq 'F') { $self->_add('*' . $self->_pop . '*') }
        elsif ($el eq 'X') { $self->_pop }
        elsif ($el eq 'L') {
            my $t = $self->_pop;
            my $url;
            if ($attr->{type} eq 'url') { $url = "$attr->{to}" }
            elsif ($attr->{type} eq 'pod') {
                my $to = defined $attr->{to} ? "$attr->{to}" : undef;
                my $sec = defined $attr->{section} ? "$attr->{section}" : undef;
                $url = defined $to ? "https://metacpan.org/pod/$to" : '';
                if (defined $sec) {
                    (my $frag = $sec) =~ s/[^A-Za-z0-9]+/-/g;
                    $url .= '#' . lc($frag =~ s/\A-|-\z//gr);
                }
            }
            $self->_add(defined $url ? "[$t]($url)" : $t);
        }
        return;
    }

    sub markdown ($class, $file) {
        my $p = $class->new;
        $p->parse_file($file);
        return $p->_md->{out} =~ s/\n{3,}/\n\n/gr =~ s/\n+\z/\n/r;
    }
}

sub readme_text () {
    return "<!-- Generated from lib/Steriol.pm by maint/pod2readme.pl: edit the POD, not this file. -->\n\n"
        . Steriol::Maint::Pod2Markdown->markdown('lib/Steriol.pm');
}

unless (caller) {
    my $text = readme_text();
    if (@ARGV && $ARGV[0] eq '--check') {
        open my $fh, '<:raw', 'README.md' or die "README.md: $!\n";
        my $old = do { local $/; <$fh> };
        utf8::encode(my $new = $text);
        if ($old ne $new) { say STDERR 'README.md is stale: run perl maint/pod2readme.pl'; exit 1 }
        exit 0;
    }
    open my $fh, '>:encoding(UTF-8)', 'README.md' or die "README.md: $!\n";
    print $fh $text;
}
1;
