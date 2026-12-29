// Compile-time distribution boundary. Only the dedicated Microsoft Store
// payload build sets this flag. Normal website/owner builds are unchanged.
const bool cassetteDropStoreBuild=bool.fromEnvironment('CASSETTEDROP_STORE_BUILD',defaultValue:false);
