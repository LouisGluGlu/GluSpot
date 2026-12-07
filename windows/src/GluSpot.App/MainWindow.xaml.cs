using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace GluSpot.App;

public sealed partial class MainWindow : Window
{
    public MainWindow()
    {
        InitializeComponent();
        // Content runs under the title bar, as on the Mac: the tab capsule sits in the window's top
        // strip and the rest of that strip drags the window.
        ExtendsContentIntoTitleBar = true;
        SetTitleBar(DragRegion);
        AppWindow.Resize(new global::Windows.Graphics.SizeInt32(1200, 780));
    }

    private void OnTabChanged(SelectorBar sender, SelectorBarSelectionChangedEventArgs args)
    {
        if (sender.SelectedItem is SelectorBarItem item)
        {
            PagePlaceholder.Text = item.Text;
        }
    }
}
