#[cfg(test)]
mod tests {
    use ros_env::vision_interfaces::msg::{MaskComparisonArray, SegmentationResult};

    #[test]
    fn vision_interfaces_messages_are_usable() {
        let out = MaskComparisonArray::default();
        assert!(out.comparisons.is_empty());
        let seg = SegmentationResult::default();
        assert!(seg.instances.is_empty());
    }
}
