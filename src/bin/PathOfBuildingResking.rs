// Release builds on Windows open no console window next to the app.
#![cfg_attr(all(windows, not(debug_assertions)), windows_subsystem = "windows")]
#![allow(non_snake_case)]

fn window_conf() -> macroquad::window::Conf {
    pob_reskin::window_conf(&pob_reskin::POE1)
}

#[macroquad::main(window_conf)]
async fn main() {
    pob_reskin::run(&pob_reskin::POE1).await;
}
