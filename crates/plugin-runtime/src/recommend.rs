//! Re-rank anonymous candidates. Only a permutation may leave the worker.
use super::{
    classifier::{exact_fields, items},
    parse, with_object,
};
use serde::{
    Deserialize, Deserializer, Serialize,
    de::{MapAccess, Visitor, value::MapAccessDeserializer},
};
use serde_json::{Value, json};

#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
struct Signals {
    score: i32,
    artist: u16,
    familiar: bool,
    recent: bool,
}

/// Require a named object at the IPC boundary. Struct deserialization alone
/// would also accept an array of positional values.
#[derive(Serialize)]
#[serde(transparent)]
pub struct Candidate(Signals);

impl<'de> Deserialize<'de> for Candidate {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        struct Named;
        impl<'de> Visitor<'de> for Named {
            type Value = Candidate;

            fn expecting(&self, f: &mut std::fmt::Formatter) -> std::fmt::Result {
                f.write_str("an anonymous rank candidate object")
            }

            fn visit_map<M: MapAccess<'de>>(self, map: M) -> Result<Candidate, M::Error> {
                Signals::deserialize(MapAccessDeserializer::new(map)).map(Candidate)
            }
        }
        deserializer.deserialize_map(Named)
    }
}

pub fn rank(package: &str, candidates: &[Candidate]) -> Result<Value, String> {
    let (manifest, code) = parse(package)?;
    let n = candidates.len();
    if !manifest.permits("recommend.rank") || !(1..=128).contains(&n) {
        return Err("未获准排序或候选数量无效".into());
    }
    let failed = "推荐插件必须返回完整且不重复的候选编号";
    let input = json!({"operation":"rank","candidates":candidates});
    with_object(&code, input.to_string().into_bytes(), failed, |object| {
        if !exact_fields(&object, &["order"]) {
            return Err(failed.into());
        }
        let mut seen = [false; 128];
        let mut order = Vec::with_capacity(n);
        for value in items(&object, "order", n, n).ok_or(failed)? {
            let index = value.as_int().ok_or(failed)? as usize;
            if index >= n || seen[index] {
                return Err(failed.into());
            }
            seen[index] = true;
            order.push(index);
        }
        Ok(json!({"order": order}))
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    const EXAMPLE: &str = include_str!("../../../apps/xl_music/assets/plugins/sense.xlplugin");
    const CLASSIFIER: &str = include_str!("../../../sdk/examples/classifier.xlplugin");

    fn candidate() -> Candidate {
        serde_json::from_value(json!({"score":25,"artist":0,"familiar":false,"recent":false}))
            .unwrap()
    }

    fn script(code: &str) -> String {
        let envelope: Value = serde_json::from_str(EXAMPLE).unwrap();
        let mut package: Value =
            serde_json::from_str(envelope["payload"].as_str().unwrap()).unwrap();
        package["code"] = json!(code);
        package.to_string()
    }

    #[test]
    fn limits_and_permissions_apply_before_ranking() {
        let large: Vec<_> = (0..129).map(|_| candidate()).collect();
        assert!(rank(EXAMPLE, &[]).is_err());
        assert!(rank(EXAMPLE, &large).is_err());
        assert!(rank(CLASSIFIER, &large[..1]).is_err());
        let result = rank(EXAMPLE, &large[..128]).unwrap();
        assert_eq!(result, json!({"order": (0..128).collect::<Vec<_>>()}));
    }

    #[test]
    fn candidates_allow_only_named_anonymous_fields() {
        let mut row = serde_json::to_value(candidate()).unwrap();
        row["title"] = json!("private");
        assert!(serde_json::from_value::<Candidate>(row).is_err());
        assert!(serde_json::from_str::<Candidate>("[25,0,false,false]").is_err());
        let code = "r => r.operation === 'rank' && Object.keys(r).length === 2 &&
            Object.keys(r.candidates[0]).sort().join() === 'artist,familiar,recent,score'
            ? {order:[1,0]} : null";
        assert_eq!(
            rank(&script(code), &[candidate(), candidate()]).unwrap(),
            json!({"order":[1,0]})
        );
    }

    #[test]
    fn reject_invalid_indices_and_hidden_properties_before_serialization() {
        for code in [
            "() => ({order:[0,0]})",
            "() => ({order:[0,2]})",
            "() => ({order:[0,-1]})",
            "() => ({order:[0,0.5]})",
            "() => ({order:[0,'1']})",
            "() => ({order:[0]})",
            "() => ({order:[1,0], extra:undefined})",
            "() => ({order:[1,0], toJSON: () => ({order:[1,0]})})",
            "() => ({order:Object.assign([0,1], {title:'extra'})})",
            "() => { Array.prototype[0] = 0; return {order:[,1]} }",
            "async () => ({order:[0,1]})",
        ] {
            assert!(
                rank(&script(code), &[candidate(), candidate()]).is_err(),
                "{code}"
            );
        }
    }
}
