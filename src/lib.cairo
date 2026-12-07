pub mod models;
pub mod rules;
pub mod systems {
    pub mod actions;
    pub mod admin;
}

#[cfg(test)]
mod tests {
    mod test_actions;
    mod test_rules;
}
