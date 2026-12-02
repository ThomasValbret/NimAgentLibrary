use std::fmt;

struct Box {
    value: i32,
}

impl Box {
    fn new(value: i32) -> Self {
        Self { value }
    }
}

fn hello(name: &str) -> String {
    format!("hi {}", name)
}

fn run() {
    let _ = hello("world");
}
