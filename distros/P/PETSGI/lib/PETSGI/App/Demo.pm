package PETSGI::App::Demo;

use strict;
use warnings;

use parent 'PETSGI::Application';
use POSIX qw(strftime);

sub new {
    my ($class, %args) = @_;
    my $self = $class->SUPER::new(%args);

    $self->view(
        name   => 'PCCDEMO.PRG',
        listed => 1,
        render => sub {
            my ($context) = @_;
            return _demo_program($context);
        },
    );

    $self->view(
        name   => 'NOW.PRG',
        listed => 1,
        render => sub {
            my ($context) = @_;
            my $program = $context->basic_program;
            $program->clear_screen(10);
            $program->print_line(20, 'PETSGI SERVER TIME');
            $program->print_line(30, '');
            $program->print_line(40, _timestamp());
            $program->print_line(50, 'UTC');
            return $program;
        },
    );

    $self->resource(
        name   => 'STATUS.SEQ',
        type   => 'SEQ',
        listed => 1,
        read   => sub {
            my ($request, $application) = @_;
            return join "\n",
                'PETSGI STATUS',
                'TARGET=' . $application->target->id,
                'BINDING=' . ($request->binding || 'UNKNOWN'),
                'GENERATED=' . _timestamp(),
                '';
        },
    );

    return $self;
}

sub _timestamp {
    return strftime('%Y-%m-%d %H:%M:%S', gmtime);
}

sub _demo_program {
    my ($context) = @_;
    my $program = $context->basic_program;
    my $target = $context->target;
    my $binding = uc($context->request->binding || 'UNKNOWN');

    $program->clear_screen(10);
    $program->line(20, 'PRINT CHR$(18);" PETSGI PCC DEMO ";CHR$(146)');
    $program->print_line(30, '');
    $program->print_line(40, 'PCC WINTER 2026');
    $program->print_line(50, 'TARGET: ' . uc($target->name));
    $program->print_line(60, 'BINDING: ' . $binding);
    $program->print_line(70, 'GENERATED: ' . _timestamp());
    $program->print_line(80, '');
    $program->print_line(90, '1  WHAT IS PETSGI?');
    $program->print_line(100, '2  WHY PERL?');
    $program->print_line(110, '3  DEVICE COMPATIBILITY');
    $program->print_line(120, 'Q  QUIT');
    $program->line(130, 'GET A$:IF A$="" THEN 130');
    $program->line(140, 'IF A$="1" THEN 300');
    $program->line(150, 'IF A$="2" THEN 500');
    $program->line(160, 'IF A$="3" THEN 700');
    $program->line(170, 'IF A$="Q" THEN END');
    $program->line(180, 'GOTO 130');

    _screen($program, 300, [
        'WHAT IS PETSGI?',
        '',
        'DISK AND FILE OPERATIONS BECOME',
        'AN APPLICATION TRANSPORT.',
        '',
        'THE SERVER MAY RESPOND WITH DATA,',
        'A DISK IMAGE, OR A NEW EXECUTABLE',
        'PROGRAM FOR THIS MACHINE.',
    ]);
    $program->line(390, 'GOSUB 900');
    $program->line(400, 'GOTO 10');

    _screen($program, 500, [
        'WHY PERL?',
        '',
        'CGI::TINY HANDLES THE CHEAP',
        'SHARED-HOSTING WEB BOUNDARY.',
        '',
        'DISPATCH::FU ROUTES DEVICE',
        'OPERATIONS AND APPLICATION STATE.',
        '',
        'THE RESPONSE CAN BE A PRG.',
    ]);
    $program->line(600, 'GOSUB 900');
    $program->line(610, 'GOTO 10');

    _screen($program, 700, [
        'TRANSPORT AND TARGET ARE SEPARATE',
        '',
        'PET 4032: PETDISK MAX',
        'X16:      SERIALCARD',
        'IEC:      MEATLOAF (EXPERIMENTAL)',
        'THE WIRE PROTOCOLS ARE DIFFERENT.',
        'THE APPLICATION CORE IS SHARED.',
        '',
        'ADD NEW TARGETS IN PERL.',
    ]);
    $program->line(800, 'GOSUB 900');
    $program->line(810, 'GOTO 10');

    $program->print_line(900, '');
    $program->print_line(910, 'PRESS ANY KEY');
    $program->line(920, 'GET A$:IF A$="" THEN 920');
    $program->line(930, 'RETURN');

    return $program;
}

sub _screen {
    my ($program, $start, $lines) = @_;
    $program->clear_screen($start);
    my $line_number = $start + 10;
    for my $line (@$lines) {
        $program->print_line($line_number, $line);
        $line_number += 10;
    }
    return $program;
}

1;
