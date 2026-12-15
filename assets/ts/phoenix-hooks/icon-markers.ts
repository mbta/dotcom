import maplibregl from "maplibre-gl";
import { MapManager } from "maplibrex";
import { ViewHook } from "phoenix_live_view";

interface MarkerEntry {
  marker: maplibregl.Marker;
  popup: maplibregl.Popup | null;
  popupHtml: string | null;
  animationGroup: string | null;
}

type Coordinates = [number, number];

interface AnimationGroup {
  position: Coordinates;
  target: Coordinates;
  frame: number | null;
  markers: Set<maplibregl.Marker>;
}

interface IconMarkersHook extends ViewHook {
  markers: Map<string, MarkerEntry>;
  animationGroups: Map<string, AnimationGroup>;
  renderMarkers(): void;
}

// Returns the entry with its popup brought in line with `popupHtml`
function syncPopup(
  entry: MarkerEntry,
  newPopupHtml: string | null
): MarkerEntry {
  const { marker, popup, popupHtml } = entry;
  if (!newPopupHtml) {
    if (popup) marker.setPopup(null);
    return { ...entry, popup: null, popupHtml: null };
  }

  const activePopup =
    popup ||
    new maplibregl.Popup({
      className: "m-schedule-line__stop-popup",
      focusAfterOpen: false
    });
  if (!popup) marker.setPopup(activePopup);
  if (popupHtml !== newPopupHtml) activePopup.setHTML(newPopupHtml);

  return { ...entry, popup: activePopup, popupHtml: newPopupHtml };
}

function groupPosition(
  hook: IconMarkersHook,
  id: string,
  target: Coordinates,
  duration: number
): Coordinates {
  let group = hook.animationGroups.get(id);
  if (!group) {
    group = { position: target, target, frame: null, markers: new Set() };
    hook.animationGroups.set(id, group);
    return target;
  }

  const reducedMotion = window.matchMedia?.("(prefers-reduced-motion: reduce)")
    .matches;
  if (duration <= 0 || reducedMotion) {
    if (group.frame !== null) cancelAnimationFrame(group.frame);
    group.frame = null;
    group.position = target;
    group.target = target;
    return target;
  }

  if (group.target[0] === target[0] && group.target[1] === target[1])
    return group.position;

  if (group.frame !== null) cancelAnimationFrame(group.frame);
  const currentGroup = group;
  const start = currentGroup.position;
  const startedAt = performance.now();
  currentGroup.target = target;

  const animate = (time: number): void => {
    const progress = Math.min(Math.max((time - startedAt) / duration, 0), 1);
    currentGroup.position =
      progress === 1
        ? target
        : [
            start[0] + (target[0] - start[0]) * progress,
            start[1] + (target[1] - start[1]) * progress
          ];
    currentGroup.markers.forEach(marker =>
      marker.setLngLat(currentGroup.position)
    );
    currentGroup.frame = progress < 1 ? requestAnimationFrame(animate) : null;
  };
  currentGroup.frame = requestAnimationFrame(animate);
  return currentGroup.position;
}

function markerOffset(source: Element): [number, number] {
  const offset = source.getAttribute("data-offset-rem");
  if (!offset) return [0, 0];

  const [x, y]: [number, number] = JSON.parse(offset);
  const rootFontSize = parseFloat(
    getComputedStyle(document.documentElement).fontSize
  );
  return [x * rootFontSize, y * rootFontSize];
}

/**
 * Hook that places custom HTML elements on a MaplibreX map.
 *
 * Set `data-map-id` to the id of the map. Set `data-z-index` to control how
 * this group's markers stack against other marker groups on the same map
 * (otherwise later-added markers draw on top). `data-animation-duration-ms`
 * optionally enables movement between coordinates. Each child with a
 * `data-coordinates` attribute (JSON `[lng, lat]`) becomes a marker, using a
 * clone of that child as the marker element. Optional attributes on each child:
 *
 *   - `data-marker-id`: stable id for the marker. When the hook updates, markers
 *     with the same id are moved in place (keeping any open popup), new ids are
 *     added, and missing ids are removed. Defaults to the child's position.
 *   - `data-animation-group`: stable id shared by layers at the same coordinate;
 *     enables synchronized movement even when the layers' marker ids change
 *   - `data-anchor`: marker anchor, e.g. "center" (default) or "bottom"
 *   - `data-rotation`: marker rotation in degrees
 *   - `data-offset-rem`: JSON `[x, y]` offset in rem relative to the coordinate
 *   - `data-popup`: HTML for a popup that opens when the marker is clicked
 */
const IconMarkers: Partial<IconMarkersHook> = {
  mounted(this: IconMarkersHook) {
    this.markers = new Map();
    this.animationGroups = new Map();
    this.renderMarkers();
  },

  updated(this: IconMarkersHook) {
    this.renderMarkers();
  },

  destroyed(this: IconMarkersHook) {
    this.animationGroups.forEach(group => {
      if (group.frame !== null) cancelAnimationFrame(group.frame);
    });
    this.animationGroups.clear();
    this.markers.forEach(({ marker }) => marker.remove());
    this.markers.clear();
  },

  renderMarkers(this: IconMarkersHook) {
    const map = MapManager.get(this.el.dataset.mapId || "");
    if (!map) return;

    const seen = new Set<string>();
    const seenGroups = new Set<string>();
    const duration = Number(this.el.dataset.animationDurationMs) || 0;

    this.el
      .querySelectorAll("[data-coordinates]")
      .forEach((source: Element, index: number) => {
        const coordinates: number[] = JSON.parse(
          source.getAttribute("data-coordinates") || "[]"
        );
        if (coordinates.length !== 2) return;

        const id = source.getAttribute("data-marker-id") || `index-${index}`;
        seen.add(id);

        const lngLat = coordinates as Coordinates;
        const animationGroup = source.getAttribute("data-animation-group");
        if (animationGroup) seenGroups.add(animationGroup);
        const position = animationGroup
          ? groupPosition(this, animationGroup, lngLat, duration)
          : lngLat;
        const rotation = Number(source.getAttribute("data-rotation")) || 0;
        const offset = markerOffset(source);
        const popupHtml = source.getAttribute("data-popup");
        const existing = this.markers.get(id);

        if (existing) {
          if (existing.animationGroup !== animationGroup) {
            this.animationGroups
              .get(existing.animationGroup || "")
              ?.markers.delete(existing.marker);
          }
          if (animationGroup)
            this.animationGroups
              .get(animationGroup)
              ?.markers.add(existing.marker);
          existing.marker
            .setLngLat(position)
            .setRotation(rotation)
            .setOffset(offset);
          this.markers.set(
            id,
            syncPopup({ ...existing, animationGroup }, popupHtml)
          );
          return;
        }

        const element = source.cloneNode(true) as HTMLElement;
        if (this.el.dataset.zIndex)
          element.style.zIndex = this.el.dataset.zIndex;

        const marker = new maplibregl.Marker({
          anchor: (source.getAttribute("data-anchor") ||
            "center") as maplibregl.PositionAnchor,
          rotation,
          element
        }).setLngLat(position);

        marker.setOffset(offset).addTo(map);
        if (animationGroup)
          this.animationGroups.get(animationGroup)?.markers.add(marker);
        this.markers.set(
          id,
          syncPopup(
            { marker, popup: null, popupHtml: null, animationGroup },
            popupHtml
          )
        );
      });

    this.markers.forEach((entry, id) => {
      if (!seen.has(id)) {
        this.animationGroups
          .get(entry.animationGroup || "")
          ?.markers.delete(entry.marker);
        entry.marker.remove();
        this.markers.delete(id);
      }
    });
    this.animationGroups.forEach((group, id) => {
      if (!seenGroups.has(id)) {
        if (group.frame !== null) cancelAnimationFrame(group.frame);
        this.animationGroups.delete(id);
      }
    });
  }
};

export default IconMarkers;
