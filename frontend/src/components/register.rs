use web_sys::HtmlInputElement;
use yew::prelude::*;

use crate::api;

#[derive(Properties, PartialEq)]
pub struct RegisterProps {
    pub on_success: Callback<String>,
    pub on_switch_to_login: Callback<()>,
}

#[function_component(Register)]
pub fn register(props: &RegisterProps) -> Html {
    let username_ref = use_node_ref();
    let password_ref = use_node_ref();
    let error = use_state(|| None::<String>);

    let onsubmit = {
        let username_ref = username_ref.clone();
        let password_ref = password_ref.clone();
        let error = error.clone();
        let on_success = props.on_success.clone();

        Callback::from(move |e: SubmitEvent| {
            e.prevent_default();
            let username = username_ref.cast::<HtmlInputElement>().unwrap().value();
            let password = password_ref.cast::<HtmlInputElement>().unwrap().value();
            let error = error.clone();
            let on_success = on_success.clone();

            wasm_bindgen_futures::spawn_local(async move {
                match api::register(&username, &password).await {
                    Ok(response) => on_success.emit(response.token),
                    Err(message) => error.set(Some(message)),
                }
            });
        })
    };

    let on_switch = {
        let on_switch_to_login = props.on_switch_to_login.clone();
        Callback::from(move |_| on_switch_to_login.emit(()))
    };

    html! {
        <div class="auth-form">
            <h2>{ "Register" }</h2>
            <form onsubmit={onsubmit}>
                <input ref={username_ref} type="text" placeholder="Username" required=true />
                <input ref={password_ref} type="password" placeholder="Password" required=true />
                <button type="submit">{ "Register" }</button>
            </form>
            if let Some(message) = (*error).clone() {
                <p class="error">{ message }</p>
            }
            <p>
                { "Already have an account? " }
                <a href="#" onclick={on_switch}>{ "Log in" }</a>
            </p>
        </div>
    }
}
