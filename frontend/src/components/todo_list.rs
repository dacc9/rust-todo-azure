use web_sys::HtmlInputElement;
use yew::prelude::*;

use crate::{api, models::Todo};

#[derive(Properties, PartialEq)]
pub struct TodoListProps {
    pub token: String,
    pub on_logout: Callback<()>,
}

#[function_component(TodoList)]
pub fn todo_list(props: &TodoListProps) -> Html {
    let todos = use_state(Vec::<Todo>::new);
    let error = use_state(|| None::<String>);
    let new_title_ref = use_node_ref();

    {
        let todos = todos.clone();
        let error = error.clone();
        let token = props.token.clone();

        use_effect_with(token.clone(), move |token| {
            let token = token.clone();
            wasm_bindgen_futures::spawn_local(async move {
                match api::list_todos(&token).await {
                    Ok(fetched) => todos.set(fetched),
                    Err(message) => error.set(Some(message)),
                }
            });
            || ()
        });
    }

    let on_add = {
        let todos = todos.clone();
        let error = error.clone();
        let token = props.token.clone();
        let new_title_ref = new_title_ref.clone();

        Callback::from(move |e: SubmitEvent| {
            e.prevent_default();
            let input = new_title_ref.cast::<HtmlInputElement>().unwrap();
            let title = input.value();
            if title.trim().is_empty() {
                return;
            }
            input.set_value("");

            let todos = todos.clone();
            let error = error.clone();
            let token = token.clone();

            wasm_bindgen_futures::spawn_local(async move {
                match api::create_todo(&token, &title).await {
                    Ok(todo) => {
                        let mut updated = (*todos).clone();
                        updated.insert(0, todo);
                        todos.set(updated);
                    }
                    Err(message) => error.set(Some(message)),
                }
            });
        })
    };

    let make_toggle = |todos: UseStateHandle<Vec<Todo>>,
                        error: UseStateHandle<Option<String>>,
                        token: String,
                        id: String,
                        done: bool| {
        Callback::from(move |_: Event| {
            let todos = todos.clone();
            let error = error.clone();
            let token = token.clone();
            let id = id.clone();

            wasm_bindgen_futures::spawn_local(async move {
                match api::update_todo(&token, &id, None, Some(!done)).await {
                    Ok(updated_todo) => {
                        let updated: Vec<Todo> = (*todos)
                            .iter()
                            .map(|t| {
                                if t.id == updated_todo.id {
                                    updated_todo.clone()
                                } else {
                                    t.clone()
                                }
                            })
                            .collect();
                        todos.set(updated);
                    }
                    Err(message) => error.set(Some(message)),
                }
            });
        })
    };

    let make_delete = |todos: UseStateHandle<Vec<Todo>>,
                        error: UseStateHandle<Option<String>>,
                        token: String,
                        id: String| {
        Callback::from(move |_: MouseEvent| {
            let todos = todos.clone();
            let error = error.clone();
            let token = token.clone();
            let id = id.clone();

            wasm_bindgen_futures::spawn_local(async move {
                match api::delete_todo(&token, &id).await {
                    Ok(()) => {
                        let updated: Vec<Todo> =
                            (*todos).iter().filter(|t| t.id != id).cloned().collect();
                        todos.set(updated);
                    }
                    Err(message) => error.set(Some(message)),
                }
            });
        })
    };

    let on_logout = {
        let on_logout = props.on_logout.clone();
        Callback::from(move |_| on_logout.emit(()))
    };

    html! {
        <div class="todo-list">
            <div class="todo-list-header">
                <h2>{ "Todos" }</h2>
                <button onclick={on_logout}>{ "Log out" }</button>
            </div>
            if let Some(message) = (*error).clone() {
                <p class="error">{ message }</p>
            }
            <form onsubmit={on_add}>
                <input ref={new_title_ref} type="text" placeholder="New todo" />
                <button type="submit">{ "Add" }</button>
            </form>
            <ul>
                { for (*todos).iter().map(|todo| {
                    let toggle = make_toggle(todos.clone(), error.clone(), props.token.clone(), todo.id.clone(), todo.done);
                    let delete = make_delete(todos.clone(), error.clone(), props.token.clone(), todo.id.clone());
                    html! {
                        <li key={todo.id.clone()}>
                            <input type="checkbox" checked={todo.done} onchange={toggle} />
                            <span class={if todo.done { "done" } else { "" }}>{ &todo.title }</span>
                            <button onclick={delete}>{ "Delete" }</button>
                        </li>
                    }
                }) }
            </ul>
        </div>
    }
}
