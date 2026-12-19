package PETSGI::Target::PET40;

use strict;
use warnings;

use PETSGI::BASIC::CursorMenu ();
use Util::H2O::More qw(baptise);

sub new {
    my ($class, %args) = @_;
    my %self = (
        id             => 'pet40',
        name           => 'Commodore PET 40-column',
        columns        => 40,
        rows           => 25,
        basic_start    => 0x0401,
        basic_version  => 4,
        cpu            => '6502',
        default_device => defined $args{default_device} ? $args{default_device} : 10,
    );
    return baptise \%self, $class,
        qw(id name columns rows basic_start basic_version cpu default_device);
}

sub render {
    my ($self, $description, %args) = @_;
    die "render requires a BASIC action callback\n" unless ref $args{action} eq 'CODE';
    return PETSGI::BASIC::CursorMenu::render(
        $description, start => $self->basic_start, columns => $self->columns,
        rows => $self->rows, action => $args{action},
        reverse_heading => 1, reverse_selected => 1,
        prepare => sub { $self->prepare_chained($_[0]) },
    );
}

# PET BASIC 4.0 preserves variables when LOAD executes inside a program.
# Stateless delivered pages instead begin with a clean variable workspace
# at the end of their own linked BASIC image. Line 1 is reserved for this.
sub prepare_chained {
    my ($self,$program)=@_;
    die "not a PET BASIC 4.0 program\n" unless $program->start==$self->basic_start;
    $program->line(1,'POKE 42,000:POKE 43,000:CLR');
    my $end=$self->basic_start+length($program->prg)-2;
    die "PET BASIC page exceeds 32K RAM\n" if $end>=0x8000;
    my ($line)=grep { $_->[0]==1 } @{$program->lines};
    # VARTAB is $2A/$2B. Fixed-width decimal fields preserve the PRG size.
    $line->[1]=sprintf('POKE 42,%03d:POKE 43,%03d:CLR',$end & 255,$end >> 8);
    return $program;
}

1;
