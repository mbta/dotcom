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
        // Close other popups before opening a new one
        const closePopups = event => {
          if (!event.target.closest(".maplibregl-marker")) return;
          Array.from(
            this.el.querySelectorAll(".maplibregl-popup-close-button")
          ).forEach(btn => {
            btn.click();
          });
        };
        this.el.addEventListener("click", closePopups, true);
        this.el.addEventListener("keydown", event => {
          if (event.code === "Enter" || event.code === "Space") {
            closePopups(event);
          }
        });
      }
    }
  }
};
