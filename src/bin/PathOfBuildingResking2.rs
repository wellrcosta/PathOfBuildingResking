#![allow(non_snake_case)]

fn window_conf() -> macroquad::window::Conf {
    pob_reskin::window_conf(&pob_reskin::POE2)
}

#[macroquad::main(window_conf)]
async fn main() {
    pob_reskin::run(&pob_reskin::POE2).await;
}
