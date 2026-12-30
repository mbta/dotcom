import hooks from "../../js/maplibrex-hooks";
import { MapHooks, MapManager } from "maplibrex";

jest.mock("maplibrex", () => ({
  MapHooks: {
    MapHook: { mounted: jest.fn(), updated: jest.fn(), destroyed: jest.fn() },
    MarkerHook: {}
  },
  MapManager: { get: jest.fn() }
}));

describe("MaplibreX hooks", () => {
  it("enables cooperative gestures and adds event handlers on each map after mounting", () => {
    const elements = [
      { id: "first", addEventListener: jest.fn() },
      { id: "second", addEventListener: jest.fn() }
    ];
    const maps = elements.map(el => ({
      el: el,
      getContainer: () => el,
      cooperativeGestures: { enable: jest.fn() }
    }));
    MapManager.get.mockImplementation(
      id => maps[elements.findIndex(el => el.id === id)]
    );

    elements.forEach((el, index) => {
      const hook = { el };
      hooks.MapHook.mounted.call(hook);
      expect(MapHooks.MapHook.mounted).toHaveBeenNthCalledWith(index + 1);
      expect(MapHooks.MapHook.mounted.mock.instances[index]).toBe(hook);
      expect(maps[index].cooperativeGestures.enable).toHaveBeenCalledTimes(1);
      expect(maps[index].el.addEventListener).toHaveBeenCalledTimes(2);
    });

    expect(hooks.MapHook.updated).toBe(MapHooks.MapHook.updated);
    expect(hooks.MapHook.destroyed).toBe(MapHooks.MapHook.destroyed);
    expect(hooks.MarkerHook).toBe(MapHooks.MarkerHook);
  });

  it("does not enable gestures on a previous map if mounting fails", () => {
    const oldMap = {
      getContainer: () => ({ id: "map" }),
      cooperativeGestures: { enable: jest.fn() }
    };
    MapManager.get.mockReturnValue(oldMap);

    hooks.MapHook.mounted.call({ el: { id: "map" } });

    expect(oldMap.cooperativeGestures.enable).not.toHaveBeenCalled();
  });
});
