import { MapHooks, MapManager } from "maplibrex";

export default {
  ...MapHooks,
  MapHook: {
    ...MapHooks.MapHook,
    mounted() {
      MapHooks.MapHook.mounted.call(this);
      const map = MapManager.get(this.el.id);
      if (map && map.getContainer() === this.el) {
        map.cooperativeGestures.enable();
      }
    }
  }
};
