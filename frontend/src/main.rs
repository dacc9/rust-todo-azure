mod api;
mod components;
mod models;

use components::{login::Login, register::Register, todo_list::TodoList};
use gloo_storage::{LocalStorage, Storage};
use yew::prelude::*;

const TOKEN_KEY: &str = "token";

#[derive(PartialEq)]
enum View {
    Login,
    Register,
}

#[function_component(App)]
fn app() -> Html {
    let token = use_state(|| LocalStorage::get::<String>(TOKEN_KEY).ok());
    let view = use_state(|| View::Login);

    let on_login_success = {
        let token = token.clone();
        Callback::from(move |new_token: String| {
            let _ = LocalStorage::set(TOKEN_KEY, &new_token);
            token.set(Some(new_token));
        })
    };

    let on_logout = {
        let token = token.clone();
        Callback::from(move |()| {
            LocalStorage::delete(TOKEN_KEY);
            token.set(None);
        })
    };

    let on_switch_to_register = {
        let view = view.clone();
        Callback::from(move |()| view.set(View::Register))
    };

    let on_switch_to_login = {
        let view = view.clone();
        Callback::from(move |()| view.set(View::Login))
    };

    match (*token).clone() {
        Some(token) => html! { <TodoList token={token} on_logout={on_logout} /> },
        None => match *view {
            View::Login => html! {
                <Login on_success={on_login_success} on_switch_to_register={on_switch_to_register} />
            },
            View::Register => html! {
                <Register on_success={on_login_success} on_switch_to_login={on_switch_to_login} />
            },
        },
    }
}

fn main() {
    wasm_logger::init(wasm_logger::Config::default());
    yew::Renderer::<App>::new().render();
}
