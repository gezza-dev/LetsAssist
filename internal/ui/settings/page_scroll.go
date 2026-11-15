package settings

import (
	"fyne.io/fyne/v2"
	"fyne.io/fyne/v2/canvas"
	"fyne.io/fyne/v2/container"
	"image/color"
)

type inputPageScroll struct{ page *container.Scroll }

type pageWheelTarget struct {
	*canvas.Rectangle
	scroll *inputPageScroll
}

func (w *pageWheelTarget) Scrolled(event *fyne.ScrollEvent) {
	if w.scroll.page != nil {
		w.scroll.page.Scrolled(event)
	}
}

func (s *inputPageScroll) wrap(input fyne.CanvasObject) fyne.CanvasObject {
	return container.NewStack(input, &pageWheelTarget{canvas.NewRectangle(color.Transparent), s})
}

func (s *inputPageScroll) wrapPage(intro string, cards ...fyne.CanvasObject) *container.Scroll {
	s.page = wrapPageScroll(intro, cards...)
	return s.page
}
