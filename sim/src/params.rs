//! Loads every `value` entry of params/*.toml under the key "file.section.name".

use std::collections::HashMap;
use std::path::Path;

#[derive(Clone, Debug)]
pub struct Params(HashMap<String, f64>);

impl Params {
    pub fn load(dir: impl AsRef<Path>) -> Result<Self, String> {
        let mut texts = Vec::new();
        let entries = std::fs::read_dir(dir.as_ref()).map_err(|e| format!("{}: {e}", dir.as_ref().display()))?;
        for entry in entries {
            let path = entry.map_err(|e| e.to_string())?.path();
            if path.extension().is_none_or(|e| e != "toml") {
                continue;
            }
            let file = path.file_stem().unwrap().to_string_lossy().into_owned();
            texts.push((file, std::fs::read_to_string(&path).map_err(|e| e.to_string())?));
        }
        Self::parse(texts.iter().map(|(file, text)| (file.as_str(), text.as_str())))
    }

    fn parse<'a>(files: impl IntoIterator<Item = (&'a str, &'a str)>) -> Result<Self, String> {
        let mut map = HashMap::new();
        for (file, text) in files {
            let table: toml::Table = text.parse().map_err(|e| format!("{file}.toml: {e}"))?;
            for (section, entries) in table.iter().filter_map(|(s, v)| v.as_table().map(|t| (s, t))) {
                for (name, item) in entries {
                    let value = item.get("value");
                    let number = value.and_then(|v| v.as_float().or_else(|| v.as_integer().map(|i| i as f64)));
                    if let Some(n) = number {
                        map.insert(format!("{file}.{section}.{name}"), n);
                    }
                }
            }
        }
        Ok(Self(map))
    }

    /// The parameters that ship with the project: inside the library in a browser, which has no folder to read.
    #[cfg(target_family = "wasm")]
    pub fn project() -> Self {
        macro_rules! files {
            ($($name:literal),*) => { [$(($name, include_str!(concat!("../../params/", $name, ".toml")))),*] };
        }
        Self::parse(files!("brakes", "chassis", "drivetrain", "engine", "engine_model", "mass_model", "materials", "model", "stiffness", "suspension", "tyres")).expect("project parameters")
    }

    /// The parameters that ship with the project.
    #[cfg(not(target_family = "wasm"))]
    pub fn project() -> Self {
        Self::load(Path::new(env!("CARGO_MANIFEST_DIR")).join("../params")).expect("project parameters")
    }

    pub fn get(&self, key: &str) -> f64 {
        *self.0.get(key).unwrap_or_else(|| panic!("missing parameter {key}"))
    }

    /// A length stored in millimetres, returned in metres.
    pub fn mm(&self, key: &str) -> f64 {
        self.get(key) / 1000.0
    }

    pub fn set(&mut self, key: &str, value: f64) {
        assert!(self.0.insert(key.to_owned(), value).is_some(), "unknown parameter {key}");
    }
}
