#!/usr/bin/env perl
use v5.40;
use blib;
use Raylib qw[:all];
use constant {
    WIDTH  => 800,
    HEIGHT => 450,
    RADIUS => 28,
    BG     => { r => 24,  g => 24,  b => 36,  a => 255 },
    BALL   => { r => 230, g => 80,  b => 120, a => 255 },
    TEXT   => { r => 230, g => 230, b => 240, a => 255 }
};
InitWindow( WIDTH, HEIGHT, 'Xeno + Affix + raylib' );
SetTargetFPS(60);
my ( $x, $y ) = ( WIDTH / 2, HEIGHT / 2 );
my ( $vx, $vy ) = ( 260, 190 );

while ( !WindowShouldClose() ) {
    my $dt = GetFrameTime();
    $x += $vx * $dt;
    $y += $vy * $dt;
    $vx = -$vx if $x - RADIUS <= 0 || $x + RADIUS >= WIDTH;
    $vy = -$vy if $y - RADIUS <= 0 || $y + RADIUS >= HEIGHT;
    BeginDrawing();
    ClearBackground(BG);
    DrawCircle( int($x), int($y), RADIUS, BALL );
    DrawText( 'Press ESC or close window to quit', 20, HEIGHT - 36, 20, TEXT );
    DrawFPS( 20, 20 );
    EndDrawing();
}
CloseWindow();
