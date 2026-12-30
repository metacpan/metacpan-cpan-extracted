package LibPerlRs::Cover::Deparse;

# The text of branches and conditions, as Devel::Cover 1.52 words it.
#
# Devel::Cover finds the branches and conditions of a sub by running
# B::Deparse over it with a few of its methods replaced: what Deparse
# prints as "if (...) {...}" is a branch, what it prints as "A && B"
# is a condition, and the text is whatever Deparse made of the
# operands. Which op is which depends on the context Deparse is in
# (precedence, statement or expression), so the only way to say the
# same thing is to ask Deparse the same way.
#
# This file is that part of Devel::Cover (Devel::Cover.pm, "deparse",
# "logop", "logassignop", "binop" and "get_cover"), with the counting
# taken out: it only says which op is a branch or a condition, at
# which statement, with which text. The XS side has the counts.
#
# The code taken from Devel::Cover is
#   Copyright 2001-2026, Paul Johnson (paul@pjcj.net)
# and, like the rest of this file, is licensed under the same terms
# as Perl itself. See the LICENSE file of this distribution.
#
# Loaded only by a process that meets a sub the database does not
# describe yet.

use strict;
use warnings;

use B qw(class ppname main_cv main_root);
use B::Deparse;

our $VERSION = '0.02';

our $Cop;      # Address of the statement we are in (localised),
               # where Devel::Cover has $File and $Line.
our $Collect;  # False while deparsing an operand for its text only.

my %Seen;
my @Out;

{
    no warnings "once";
    *is_scope       = \&B::Deparse::is_scope;
    *is_ifelse_cont = \&B::Deparse::is_ifelse_cont;
}

my %Original;
BEGIN {
    $Original{deparse}      = \&B::Deparse::deparse;
    $Original{logop}        = \&B::Deparse::logop;
    $Original{logassignop}  = \&B::Deparse::logassignop;
    $Original{binop}        = \&B::Deparse::binop;
    $Original{const_dumper} = \&B::Deparse::const_dumper;
    $Original{const}        = \&B::Deparse::const if defined &B::Deparse::const;
}

sub esc {
    my ($s) = @_;
    $s = "" unless defined $s;
    $s =~ s/\\/\\\\/g;
    $s =~ s/\t/\\t/g;
    $s =~ s/\n/\\n/g;
    $s =~ s/\r/\\r/g;
    $s
}

sub add_branch {
    my ($op, $text, $cop) = @_;
    return unless $Collect;
    $text =~ s/^\s+//;
    $text =~ s/\s+$//;
    push @Out, join "\t", "b", $$op, $cop || 0, esc($text);
}

sub add_condition {
    my ($op, $strop, $left, $right) = @_;
    return unless $Collect;
    push @Out, join "\t", "c", $$op, $Cop || 0, esc($strop), esc($left), esc($right);
}

sub const_dumper {
    no warnings "redefine";
    local *B::Deparse::deparse      = $Original{deparse};
    local *B::Deparse::logop        = $Original{logop};
    local *B::Deparse::logassignop  = $Original{logassignop};
    local *B::Deparse::binop        = $Original{binop};
    local *B::Deparse::const_dumper = $Original{const_dumper};
    local *B::Deparse::const        = $Original{const} if $Original{const};
    $Original{const_dumper}->(@_);
}

sub const {
    no warnings "redefine";
    local *B::Deparse::deparse      = $Original{deparse};
    local *B::Deparse::logop        = $Original{logop};
    local *B::Deparse::logassignop  = $Original{logassignop};
    local *B::Deparse::binop        = $Original{binop};
    local *B::Deparse::const_dumper = $Original{const_dumper};
    $Original{const}->(@_);
}

sub deparse {
    my $self = shift;
    my ($op, $cx) = @_;

    my $deparse;

    if ($Collect) {
        my $class = class($op);
        my $null  = $class eq "NULL";
        my $name  = $op->can("name") ? $op->name : "Unknown";

        return "" if $name eq "padrange";

        unless ($Seen{statement}{$$op} || $Seen{other}{$$op}) {
            # Collect everything under here
            local $Cop = $Cop;
            no warnings "redefine";
            my $use_dumper = $class eq "SVOP" && $name eq "const";
            local $self->{use_dumper} = 1 if $use_dumper;
            require Data::Dumper if $use_dumper;
            $deparse = eval { local $^W; $Original{deparse}->($self, @_) };
            $deparse =~ s/^\010+//mg if defined $deparse;
            $deparse = "Deparse error: $@" if $@;
        }

        if ($class eq "COP") {
            my $nnnext = "";
            eval {
                my $next  = $op->next;
                my $nnext = $next && $next->next;
                $nnnext = $nnext && $nnext->next;
            };
            if ($nnnext) {
                $Cop = $$op unless $Seen{statement}{$$op}++;
            }
        } elsif (!$null && $name eq "null" && ppname($op->targ) eq "pp_nextstate") {
            $Cop = $$op unless $Seen{statement}{$$op}++;
        } elsif ($Seen{other}{$$op}++) {
            return ""  # Only report on each op once
        } elsif ($name eq "cond_expr") {
            local $Cop = $Cop;
            my $cond  = $op->first;
            my $true  = $cond->sibling;
            my $false = $true->sibling;
            if (!(
                   $cx < 1
                && $self->{'expand'} < 7
                && (
                    class($false) eq "NULL"   # sub:  empty else optimised to NULL
                    || $false->name eq "null" # main: empty else optimised to null op
                    || ((is_scope($true) && $true->name ne "null")
                        && (is_scope($false) || is_ifelse_cont($false)))
                )
            ))
            {
                { local $Collect; $cond = $self->deparse($cond, 8) }
                add_branch($op, "$cond ? :", $Cop);
            } else {
                { local $Collect; $cond = $self->deparse($cond, 1) }
                add_branch($op, "if ($cond) { }", $Cop);
                while (class($false) ne "NULL" && is_ifelse_cont($false)) {
                    my $newop   = $false->first;
                    my $newcond = $newop->first;
                    my $newtrue = $newcond->sibling;
                    if ($newcond->name eq "lineseq") {
                        # lineseq to ensure correct line numbers in elsif()
                        $newcond = $newcond->first->sibling;
                    }
                    # last in chain is OP_AND => no else
                    $false = $newtrue->sibling;
                    { local $Collect; $newcond = $self->deparse($newcond, 1) }
                    add_branch($newop, "elsif ($newcond) { }", $Cop);
                }
            }
        }
    } else {
        local $Cop = $Cop;
        $deparse = eval { local $^W; $Original{deparse}->($self, @_) };
        $deparse = "" unless defined $deparse;
        $deparse =~ s/^\010+//mg;
        $deparse = "Deparse error: $@" if $@;
    }

    $deparse
}

sub logop {
    my $self = shift;
    my ($op, $cx, $lowop, $lowprec, $highop, $highprec, $blockname) = @_;
    my $left  = $op->first;
    my $right = $op->first->sibling;
    my $cop   = $Cop;

    $blockname &&= $self->keyword($blockname);
    if ($cx < 1 && is_scope($right) && $blockname && $self->{expand} < 7) {
        # if ($a) {$b}
        $left  = $self->deparse($left,  1);
        $right = $self->deparse($right, 0);
        add_branch($op, "$blockname ($left)", $cop)
            unless $Seen{branch}{$$op}++;
        return "$blockname ($left) {\n\t$right\n\b}\cK"
    } elsif ($cx < 1 && $blockname && !$self->{parens} && $self->{expand} < 7) {
        # $b if $a
        $right = $self->deparse($right, 1);
        $left  = $self->deparse($left,  1);
        add_branch($op, "$blockname $left", $cop)
            unless $Seen{branch}{$$op}++;
        return "$right $blockname $left"
    } elsif ($cx > $lowprec && $highop) {
        # $a && $b
        {
            local $Collect;
            $left  = $self->deparse_binop_left($op, $left, $highprec);
            $right = $self->deparse_binop_right($op, $right, $highprec);
        }
        add_condition($op, $highop, $left, $right)
            unless $Seen{condition}{$$op}++;
        return $self->maybe_parens("$left $highop $right", $cx, $highprec)
    } else {
        # $a and $b
        $left  = $self->deparse_binop_left($op, $left, $lowprec);
        $right = $self->deparse_binop_right($op, $right, $lowprec);
        add_condition($op, $lowop, $left, $right)
            unless $Seen{condition}{$$op}++;
        return $self->maybe_parens("$left $lowop $right", $cx, $lowprec)
    }
}

sub logassignop {
    my $self = shift;
    my ($op, $cx, $opname) = @_;
    my $left  = $op->first;
    my $right = $op->first->sibling->first;  # skip sassign
    $left  = $self->deparse($left,  7);
    $right = $self->deparse($right, 7);
    add_condition($op, $opname, $left, $right);
    return $self->maybe_parens("$left $opname $right", $cx, 7);
}

sub binop {
    my $self = shift;
    my ($op, $cx, $opname, $prec, $flags) = (@_, 0);
    if ($] >= 5.041012
        && ($opname eq "xor" || $opname eq "^^" && !$Seen{condition}{$$op}++))
    {
        my $left  = $op->first;
        my $right = $op->last;
        {
            local $Collect;
            $left  = $self->deparse_binop_left($op, $left, $prec);
            $right = $self->deparse_binop_right($op, $right, $prec);
        }
        add_condition($op, $opname, $left, $right);
    }
    $Original{binop}->($self, $op, $cx, $opname, $prec, $flags)
}

sub one {
    my ($cv, $main) = @_;
    my $deparse = B::Deparse->new;
    $deparse->{curcv} = $cv;

    no warnings "redefine";
    local *B::Deparse::deparse      = \&deparse;
    local *B::Deparse::logop        = \&logop;
    local *B::Deparse::logassignop  = \&logassignop;
    local *B::Deparse::binop        = \&binop;
    local *B::Deparse::const_dumper = \&const_dumper;
    local *B::Deparse::const        = \&const if $Original{const};

    $main ? $deparse->deparse(main_root, 0) : $deparse->deparse_sub($cv, 0);
}

# $want: the lines "kind <TAB> root address <TAB> CV address <TAB>
# flags" the XS side asked with, kind being "m" for the main program
# and "s" for anything else; those with "d" among the flags are for
# us. Returns, per such line, "r <TAB> root" and, in the
# order Devel::Cover would have met them,
#   b <TAB> op <TAB> cop <TAB> text
#   c <TAB> op <TAB> cop <TAB> operator <TAB> left <TAB> right
# with addresses in decimal.
sub describe {
    my ($want) = @_;
    local ($@, $!, $_);
    local @SIG{qw(__DIE__ __WARN__)};
    local ($Cop, $Collect) = (0, 1);
    %Seen = ();
    @Out  = ();
    for my $line (split /\n/, $want) {
        my ($kind, $root, $addr, $flags) = split /\t/, $line;
        next unless defined $flags && $flags =~ /d/ && $kind =~ /^[ms]$/;
        push @Out, "r\t$root";
        local $Cop = 0;
        eval {
            if ($kind eq "m") {
                one(main_cv, 1);
            } else {
                # A B object is a blessed reference to the address.
                one(bless(\(my $a = $addr + 0), "B::CV"), 0);
            }
            1
        };
    }
    %Seen = ();
    my $out = join "\n", @Out;
    @Out = ();
    $out
}

1;
